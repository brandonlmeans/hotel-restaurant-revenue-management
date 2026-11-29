# Filling Rooms: Hotel Revenue Management Analysis

- **Tools:** SQL (Google BigQuery) · Power BI · DAX
- **Data:** 119,390 real hotel bookings (Resort Hotel and City Hotel, Portugal, Jul 2015 – Aug 2017)
- **Author:** Brandon Means · [LinkedIn](https://www.linkedin.com/in/brandonlmeans) · [Portfolio](https://github.com/brandonlmeans)

A revenue manager asks one question every day: *are we charging the right price, through the right channel, to the right guest, at the right time?* This project answers that question for two hotels using the metrics hotel revenue teams work with: **Occupancy, ADR, RevPAR, cancellation rate, channel cost and booking pace.**

![Overview dashboard](screenshots/1_overview.jpg)

---

## Key findings

**1. Same RevPAR, two different strategies.**
The City Hotel charges more and fills fewer rooms. The Resort charges less and fills more. Both end up with nearly the same revenue per available room.

| Hotel | Occupancy* | ADR | RevPAR | Cancel rate |
|---|---|---|---|---|
| City Hotel | 74.9% | $106.93 | $80.08 | 41.8% |
| Resort Hotel | 80.5% | $96.60 | $77.71 | 27.8% |

**2. The Resort makes its year in summer, and September may be underpriced.**
August 2016 RevPAR ($175) was about 8x January ($21). In June, August and September the Resort was about 96% full each month, but the rate was $92, $181 and $99. September filled as well as August at about half the price.

**3. Direct bookings are worth the most.**
After an assumed travel agent commission, a direct booking at the Resort brings in about **$128 a night vs. $93** from online travel agents. Direct bookings are **16% of Resort room-nights but 24% of net revenue.** Offline travel agents and tour operators fill a third of Resort nights but bring in only a quarter of net revenue.

**4. The further ahead a booking is made, the more likely it cancels.**
At the City Hotel, 12% of bookings made 0–7 days before arrival cancel, against **71%** of bookings made a year or more out.

**5. "Canceled" is not the same as "lost revenue."**
Bookings with a *non-refundable* deposit show a ~99% cancel rate at the City Hotel. The hotel most likely kept those payments, so counting them as lost revenue would overstate the problem. This is a known quirk of the dataset, and it shows why the numbers need to be checked against how the business actually works.

**6. About 30% of rooms are booked in the last 30 days.**
That last month before arrival is when changing the rate matters most. Resort guests book further ahead: 50% of Resort room-nights are on the books 90 days out, against 39% for the City Hotel.

\* Occupancy is measured against each hotel's busiest night (see Assumptions).

---

## Dashboard (Power BI, 4 pages)

| Page | What it shows |
|---|---|
| Overview | Occupancy, ADR and RevPAR cards; monthly RevPAR by hotel; hotel filter |
| Cancellations | Cancel rate by booking lead time and by deposit type |
| Channel Value | Each channel's share of room-nights vs. share of net revenue; net ADR after commission |
| Booking Pace | Pickup curve: % of final room-nights already booked X days before arrival |

<p>
<img src="screenshots/2_cancellations.jpg" width="49%">
<img src="screenshots/3_channel_value.jpg" width="49%">
</p>

![Booking pace](screenshots/4_booking_pace.jpg)

The free version of Power BI can't publish online, so the full report is included as [`Hotel_Revenue_Dashboard.pbix`](Hotel_Revenue_Dashboard.pbix) (open it in Power BI Desktop).

---

## How it was built

**SQL (BigQuery):** [`hotel_revenue_analysis.sql`](hotel_revenue_analysis.sql)

| Step | What it does |
|---|---|
| 0 | Data-quality checks (negative rates, outliers, zero-guest bookings, missing values) |
| 1 | Clean bookings table: real arrival dates, nights, room revenue, lead-time buckets |
| 2 | One row per occupied room per night (`GENERATE_DATE_ARRAY` + `UNNEST`) |
| 3 | Daily and monthly Occupancy, ADR, RevPAR; check that RevPAR = Occupancy × ADR |
| 4 | Cancellations by segment, lead time and deposit type |
| 5 | Channel value net of commission (window functions for share of total) |
| 6 | Pickup curve: % of room-nights booked at each checkpoint before arrival |

**Power BI measures (DAX).** The KPIs are calculated from totals, not by averaging percentages:
```DAX
Occupancy % = DIVIDE(SUM(monthly_kpis[room_nights_sold]), SUM(monthly_kpis[room_nights_available]))
ADR $       = DIVIDE(SUM(monthly_kpis[room_revenue]),     SUM(monthly_kpis[room_nights_sold]))
RevPAR $    = DIVIDE(SUM(monthly_kpis[room_revenue]),     SUM(monthly_kpis[room_nights_available]))
Cancel Rate % = DIVIDE(SUM(bookings[is_canceled]), COUNTROWS(bookings))
```

**Data cleaning.** I removed 182 of 119,390 rows: 1 negative rate, 1 extreme rate outlier, and 180 bookings with zero guests. 4 missing child counts were stored as "NA" and treated as 0. Check: RevPAR equals Occupancy × ADR within $0.01 for all 52 hotel-months.

---

## Assumptions and limits

- **Room counts:** the data doesn't include them, so each hotel's capacity is set to its busiest night (City 226 rooms, Resort 187). Occupancy is therefore relative to that peak night. It's good for comparing periods, but it isn't the hotel's true occupancy.
- **Commission:** 18% for online travel agents and 20% for offline agents/tour operators, based on typical industry ranges. These rates are not in the data.
- **ADR per night:** the data gives one average rate per stay, so every night of a stay gets the same rate. This evens out weekend and weekday price differences.
- **Edges:** July 2015 is a partial first month.
- **What this is not:** a pricing tool for future dates. The data has no competitor rates, events, or live on-the-books bookings. The next phase (below) moves in that direction.

---

## Next phase: rate recommender

Treat one day in the data as "today", count what was already booked for each of the next 90 nights, and compare it with the normal booking pace from the pickup curve. If a date is **ahead of pace**, recommend raising the rate; if it's **behind pace**, recommend holding or lowering it. Then back-test the recommendations against what actually happened.

---

## Data source

Nuno Antonio, Ana de Almeida, Luis Nunes (2019). *Hotel booking demand datasets.* Data in Brief, 22, 41–49. [doi:10.1016/j.dib.2018.11.126](https://doi.org/10.1016/j.dib.2018.11.126). Accessed through [Kaggle](https://www.kaggle.com/datasets/jessemostipak/hotel-booking-demand) (CC BY 4.0).

## About me

I work the front desk at a boutique resort in the Florida Keys and spent 14 years running pizza restaurants, including as a Director of Operations. I'm building a data analytics portfolio focused on hospitality. See my other projects on my [GitHub profile](https://github.com/brandonlmeans).
