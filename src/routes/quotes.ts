import { Router } from "express";
import { priceBooking } from "../rules/pricing";
import { BookingInput, resolve } from "./booking-input";

export const quotesRouter = Router();

/** Price a booking without making it. */
quotesRouter.post("/", (req, res) => {
  const input = BookingInput.parse(req.body);
  const { member, court } = resolve(input);
  res.json(priceBooking(member.tier, court, input.date, input.startHour, input.hours, input.guests));
});
