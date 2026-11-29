/* =====================================================================
   Project 5, Part A: Hotel Revenue Management
   Brandon Means | Google BigQuery (Standard SQL)

   Data: "Hotel Booking Demand" (Antonio, Almeida & Nunes, 2019, Data in Brief)
         Kaggle file: hotel_bookings.csv (~119k bookings, Resort Hotel + City Hotel,
         arrivals Jul 2015 - Aug 2017)

   Setup: create a dataset named hotel_revenue and load hotel_bookings.csv
          as table bookings_raw (schema: auto-detect, header row = 1).
          Run the steps in order. Each CREATE builds a table the next step uses.

   Assumptions (say these in the README; they are the analyst's choices):
     A1. The dataset has no room counts, so each hotel's capacity is set to
         the busiest night it ever sold. Occupancy is "vs. peak night."
     A2. Commission: Online TA = 18%, Offline TA/TO = 20%, everything else 0%.
         These are typical industry ranges, not figures from the data.
     A3. ADR in the data is the average nightly rate for the stay, so every
         night of a stay gets the same ADR.
   ===================================================================== */


/* ---------------------------------------------------------------------
   STEP 0: Data-quality checks (run first, write the numbers down)
   --------------------------------------------------------------------- */
SELECT
  COUNT(*)                                                    AS total_rows,
  COUNTIF(adr < 0)                                            AS negative_adr,
  COUNTIF(adr > 1000)                                         AS adr_over_1000,
  COUNTIF(stays_in_weekend_nights + stays_in_week_nights = 0) AS zero_night_stays,
  COUNTIF(adults + IFNULL(SAFE_CAST(children AS INT64), 0) + babies = 0) AS zero_guests,
  COUNTIF(SAFE_CAST(children AS INT64) IS NULL)               AS missing_children,
  MIN(arrival_date_year)                                      AS first_year,
  MAX(arrival_date_year)                                      AS last_year
FROM hotel_revenue.bookings_raw;


/* ---------------------------------------------------------------------
   STEP 1: Clean bookings table (one row per booking)
   --------------------------------------------------------------------- */
CREATE OR REPLACE TABLE hotel_revenue.bookings AS
WITH base AS (
  SELECT
    ROW_NUMBER() OVER ()                                   AS booking_id,
    hotel,
    is_canceled,
    reservation_status,                                    -- Check-Out / Canceled / No-Show
    lead_time,
    DATE(
      arrival_date_year,
      EXTRACT(MONTH FROM PARSE_DATE('%B', arrival_date_month)),
      arrival_date_day_of_month
    )                                                      AS arrival_date,
    stays_in_weekend_nights + stays_in_week_nights         AS nights,
    adults,
    IFNULL(SAFE_CAST(children AS INT64), 0)                AS children,
    babies,
    market_segment,
    distribution_channel,
    customer_type,
    deposit_type,
    is_repeated_guest,
    adr
  FROM hotel_revenue.bookings_raw
)
SELECT
  *,
  DATE_ADD(arrival_date, INTERVAL nights DAY)              AS departure_date,
  DATE_SUB(arrival_date, INTERVAL lead_time DAY)           AS booking_date,
  adr * nights                                             AS room_revenue,
  CASE
    WHEN lead_time <= 7   THEN '1) 0-7 days'
    WHEN lead_time <= 30  THEN '2) 8-30 days'
    WHEN lead_time <= 90  THEN '3) 31-90 days'
    WHEN lead_time <= 180 THEN '4) 91-180 days'
    WHEN lead_time <= 365 THEN '5) 181-365 days'
    ELSE                       '6) 365+ days'
  END                                                      AS lead_time_bucket
FROM base
WHERE adr >= 0                                  -- drop negative rates
  AND adr < 1000                                -- drop extreme outlier(s)
  AND adults + children + babies > 0;           -- drop bookings with no guests
-- Zero-night (day-use) bookings are kept here but left out of room-night math.


/* ---------------------------------------------------------------------
   STEP 2: Room-nights table (one row per occupied room per night)
   Only stays that happened (not canceled, not no-show).
   --------------------------------------------------------------------- */
CREATE OR REPLACE TABLE hotel_revenue.room_nights AS
SELECT
  b.booking_id,
  b.hotel,
  stay_date,
  b.adr,
  b.market_segment,
  b.distribution_channel,
  b.customer_type
FROM hotel_revenue.bookings AS b,
UNNEST(GENERATE_DATE_ARRAY(b.arrival_date,
                           DATE_SUB(b.departure_date, INTERVAL 1 DAY))) AS stay_date
WHERE b.is_canceled = 0
  AND b.nights > 0;


/* ---------------------------------------------------------------------
   STEP 3: Daily KPIs (occupancy, ADR, RevPAR) per hotel
   Q1: When is demand high, and does the rate keep up?
   --------------------------------------------------------------------- */
CREATE OR REPLACE TABLE hotel_revenue.daily_kpis AS
WITH daily AS (
  SELECT
    hotel,
    stay_date,
    COUNT(*)  AS rooms_sold,
    SUM(adr)  AS room_revenue
  FROM hotel_revenue.room_nights
  WHERE stay_date BETWEEN '2015-07-01' AND '2017-08-31'   -- stay inside the data window
  GROUP BY hotel, stay_date
),
capacity AS (                                              -- assumption A1
  SELECT hotel, MAX(rooms_sold) AS rooms_available
  FROM daily
  GROUP BY hotel
)
SELECT
  d.hotel,
  d.stay_date,
  FORMAT_DATE('%A', d.stay_date)                     AS day_of_week,
  d.rooms_sold,
  c.rooms_available,
  d.room_revenue,
  SAFE_DIVIDE(d.rooms_sold,   c.rooms_available)     AS occupancy,
  SAFE_DIVIDE(d.room_revenue, d.rooms_sold)          AS adr,
  SAFE_DIVIDE(d.room_revenue, c.rooms_available)     AS revpar
FROM daily AS d
JOIN capacity AS c USING (hotel);


-- 3b. Monthly KPIs (export this one for Power BI)
CREATE OR REPLACE TABLE hotel_revenue.monthly_kpis AS
SELECT
  hotel,
  DATE_TRUNC(stay_date, MONTH)                              AS month,
  SUM(rooms_sold)                                           AS room_nights_sold,
  SUM(rooms_available)                                      AS room_nights_available,
  ROUND(SUM(room_revenue), 2)                               AS room_revenue,
  ROUND(SAFE_DIVIDE(SUM(rooms_sold),   SUM(rooms_available)), 4) AS occupancy,
  ROUND(SAFE_DIVIDE(SUM(room_revenue), SUM(rooms_sold)), 2)      AS adr,
  ROUND(SAFE_DIVIDE(SUM(room_revenue), SUM(rooms_available)), 2) AS revpar
FROM hotel_revenue.daily_kpis
GROUP BY hotel, month
ORDER BY hotel, month;


-- 3c. Check: RevPAR should equal Occupancy x ADR (difference ~ 0)
SELECT
  hotel,
  month,
  revpar,
  ROUND(occupancy * adr, 2)          AS occ_x_adr,
  ROUND(revpar - occupancy * adr, 2) AS difference
FROM hotel_revenue.monthly_kpis
ORDER BY ABS(revpar - occupancy * adr) DESC
LIMIT 10;


-- 3d. Day-of-week pattern (weekend vs weekday demand and rate)
SELECT
  hotel,
  day_of_week,
  ROUND(AVG(occupancy), 3) AS avg_occupancy,
  ROUND(AVG(adr), 2)       AS avg_adr,
  ROUND(AVG(revpar), 2)    AS avg_revpar
FROM hotel_revenue.daily_kpis
GROUP BY hotel, day_of_week
ORDER BY hotel, avg_revpar DESC;


/* ---------------------------------------------------------------------
   STEP 4: Cancellations: how much revenue walks out the door?
   Q2: Which channels, lead times, and deposit types cancel most?
   --------------------------------------------------------------------- */

-- 4a. By market segment
SELECT
  hotel,
  market_segment,
  COUNT(*)                                                      AS bookings,
  SUM(is_canceled)                                              AS canceled,
  ROUND(AVG(is_canceled), 3)                                    AS cancel_rate,
  ROUND(SUM(IF(is_canceled = 1, room_revenue, 0)), 0)           AS canceled_revenue,
  ROUND(SAFE_DIVIDE(SUM(IF(is_canceled = 1, room_revenue, 0)),
                    SUM(room_revenue)), 3)                      AS share_of_booked_revenue_lost
FROM hotel_revenue.bookings
GROUP BY hotel, market_segment
ORDER BY hotel, canceled_revenue DESC;

-- 4b. By lead-time bucket (do far-out bookings cancel more?)
SELECT
  hotel,
  lead_time_bucket,
  COUNT(*)                                            AS bookings,
  ROUND(AVG(is_canceled), 3)                          AS cancel_rate,
  ROUND(SUM(IF(is_canceled = 1, room_revenue, 0)), 0) AS canceled_revenue
FROM hotel_revenue.bookings
GROUP BY hotel, lead_time_bucket
ORDER BY hotel, lead_time_bucket;

-- 4c. By deposit type
-- Look closely at "Non Refund": if those bookings cancel a lot, the hotel
-- may still have kept the money. That is a finding worth explaining.
SELECT
  hotel,
  deposit_type,
  COUNT(*)                           AS bookings,
  ROUND(AVG(is_canceled), 3)         AS cancel_rate,
  COUNTIF(reservation_status = 'No-Show') AS no_shows
FROM hotel_revenue.bookings
GROUP BY hotel, deposit_type
ORDER BY hotel, bookings DESC;


/* ---------------------------------------------------------------------
   STEP 5: Channel mix, net of commission
   Q3: Which channel is really worth the most per room-night?
   --------------------------------------------------------------------- */
CREATE OR REPLACE TABLE hotel_revenue.channel_value AS
WITH commission AS (                                        -- assumption A2
  SELECT * FROM UNNEST([
    STRUCT('Online TA'     AS market_segment, 0.18 AS commission_rate),
    STRUCT('Offline TA/TO' AS market_segment, 0.20 AS commission_rate)
  ])
),
seg AS (
  SELECT
    b.hotel,
    b.market_segment,
    IFNULL(c.commission_rate, 0)                                   AS commission_rate,
    COUNT(*)                                                       AS bookings,
    AVG(b.is_canceled)                                             AS cancel_rate,
    COUNTIF(b.is_canceled = 0 AND b.nights > 0)                    AS stays,
    SUM(IF(b.is_canceled = 0, b.nights, 0))                        AS room_nights,
    SUM(IF(b.is_canceled = 0, b.room_revenue, 0))                  AS gross_revenue,
    SUM(IF(b.is_canceled = 0, b.room_revenue, 0))
      * (1 - IFNULL(c.commission_rate, 0))                         AS net_revenue
  FROM hotel_revenue.bookings AS b
  LEFT JOIN commission AS c USING (market_segment)
  GROUP BY b.hotel, b.market_segment, c.commission_rate
)
SELECT
  hotel,
  market_segment,
  commission_rate,
  bookings,
  ROUND(cancel_rate, 3)                                                AS cancel_rate,
  room_nights,
  ROUND(gross_revenue, 0)                                              AS gross_revenue,
  ROUND(net_revenue, 0)                                                AS net_revenue,
  ROUND(SAFE_DIVIDE(gross_revenue, room_nights), 2)                    AS gross_adr,
  ROUND(SAFE_DIVIDE(net_revenue,   room_nights), 2)                    AS net_adr,
  -- What one booking is worth once cancellations AND commission are counted:
  ROUND(SAFE_DIVIDE(net_revenue, bookings), 2)                         AS net_value_per_booking,
  ROUND(SAFE_DIVIDE(room_nights,  SUM(room_nights)  OVER (PARTITION BY hotel)), 3) AS share_of_room_nights,
  ROUND(SAFE_DIVIDE(net_revenue,  SUM(net_revenue)  OVER (PARTITION BY hotel)), 3) AS share_of_net_revenue
FROM seg
ORDER BY hotel, net_revenue DESC;

SELECT * FROM hotel_revenue.channel_value;


/* ---------------------------------------------------------------------
   STEP 6: Booking pace: how far ahead do guests book?
   Q4: When should the hotel raise or drop rates?
   --------------------------------------------------------------------- */

-- 6a. Pickup curve: % of final room-nights already booked X days before arrival
CREATE OR REPLACE TABLE hotel_revenue.pickup_curve AS
WITH stays AS (
  SELECT hotel, market_segment, lead_time, nights
  FROM hotel_revenue.bookings
  WHERE is_canceled = 0 AND nights > 0
),
checkpoints AS (
  SELECT d AS days_before_arrival
  FROM UNNEST([365, 270, 180, 120, 90, 60, 45, 30, 21, 14, 7, 3, 1, 0]) AS d
)
SELECT
  s.hotel,
  c.days_before_arrival,
  ROUND(SAFE_DIVIDE(SUM(IF(s.lead_time >= c.days_before_arrival, s.nights, 0)),
                    SUM(s.nights)), 3) AS pct_of_room_nights_booked
FROM stays AS s
CROSS JOIN checkpoints AS c
GROUP BY s.hotel, c.days_before_arrival
ORDER BY s.hotel, c.days_before_arrival DESC;

SELECT * FROM hotel_revenue.pickup_curve;

-- 6b. Lead time and rate by segment (do early bookers pay less?)
SELECT
  hotel,
  market_segment,
  COUNT(*)                                         AS stays,
  APPROX_QUANTILES(lead_time, 2)[OFFSET(1)]        AS median_lead_time_days,
  ROUND(SAFE_DIVIDE(SUM(room_revenue), SUM(nights)), 2) AS adr
FROM hotel_revenue.bookings
WHERE is_canceled = 0 AND nights > 0
GROUP BY hotel, market_segment
HAVING stays >= 100
ORDER BY hotel, median_lead_time_days;

-- 6c. ADR by lead-time bucket
SELECT
  hotel,
  lead_time_bucket,
  COUNT(*)                                              AS stays,
  ROUND(SAFE_DIVIDE(SUM(room_revenue), SUM(nights)), 2) AS adr
FROM hotel_revenue.bookings
WHERE is_canceled = 0 AND nights > 0
GROUP BY hotel, lead_time_bucket
ORDER BY hotel, lead_time_bucket;


/* ---------------------------------------------------------------------
   EXPORT for Power BI (BigQuery: open each table > Export > CSV, or
   Power BI Desktop > Get Data > Google BigQuery):
     hotel_revenue.monthly_kpis
     hotel_revenue.daily_kpis
     hotel_revenue.channel_value
     hotel_revenue.pickup_curve
     hotel_revenue.bookings   (for cancellation slicers)
   --------------------------------------------------------------------- */
