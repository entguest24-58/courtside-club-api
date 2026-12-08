import { Router } from "express";
import { HttpError } from "../errors";
import { assertCanBook } from "../rules/bookingPolicy";
import { refundFor } from "../rules/cancellation";
import { priceBooking } from "../rules/pricing";
import { bookings, nextId } from "../store";
import { BookingInput, resolve } from "./booking-input";

export const bookingsRouter = Router();

bookingsRouter.post("/", (req, res) => {
  const input = BookingInput.parse(req.body);
  const { member, court } = resolve(input);
  const now = new Date();
  assertCanBook(member, court.id, input.date, input.startHour, input.hours, now);
  const price = priceBooking(member.tier, court, input.date, input.startHour, input.hours, input.guests);
  const booking = {
    id: nextId("bk"),
    memberId: member.id,
    courtId: court.id,
    date: input.date,
    startHour: input.startHour,
    hours: input.hours,
    guests: input.guests,
    price: price.total,
    status: "confirmed" as const,
    createdAt: now.toISOString(),
  };
  bookings.set(booking.id, booking);
  res.status(201).json({ ...booking, priceBreakdown: price });
});

bookingsRouter.get("/:id", (req, res) => {
  const booking = bookings.get(req.params.id);
  if (!booking) throw new HttpError(404, "booking_not_found", "No such booking.");
  res.json(booking);
});

bookingsRouter.post("/:id/cancel", (req, res) => {
  const booking = bookings.get(req.params.id);
  if (!booking) throw new HttpError(404, "booking_not_found", "No such booking.");
  const now = new Date();
  const refund = refundFor(booking, now);
  booking.status = "cancelled";
  booking.refund = refund;
  booking.cancelledAt = now.toISOString();
  res.json(booking);
});
