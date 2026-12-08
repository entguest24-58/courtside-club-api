# Courtside bookings API

Court booking service for the Courtside racket club. Members book outdoor and indoor courts by the hour,
get a price quote first, and can cancel for a refund.

## Run

```bash
npm ci
npm run build
npm start            # listens on PORT (default 3000)
```

Data is kept in memory; the four courts are seeded at start-up.

## Endpoints

| Method | Path | What it does |
|---|---|---|
| GET | /health | liveness |
| POST | /members | register a member (`name`, `email`, `tier`: standard or premium) |
| GET | /members/:id | one member |
| GET | /members/:id/bookings | a member's bookings |
| GET | /courts | the club's courts |
| POST | /quotes | price a booking without making it |
| POST | /bookings | book a court (`memberId`, `courtId`, `date`, `startHour`, `hours`, optional `guests`) |
| GET | /bookings/:id | one booking |
| POST | /bookings/:id/cancel | cancel a booking and get the refund |

## Guests

A booking (and a quote) can include up to 3 guests via `guests` (default 0). Each guest costs £6 per booking,
whatever the length. The premium discount applies only to the court price, never to guest fees. Quotes and the
booking's `priceBreakdown` show the fee as its own `guestFee` line (`guests`, `perGuest`, `amount`), and `total`
includes it. More than 3 guests is refused with `422 too_many_guests`.
