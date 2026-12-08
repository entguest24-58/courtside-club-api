import { Court, Tier } from "../store";
import {
  GUEST_FEE,
  INDOOR_SURCHARGE,
  OFF_PEAK_RATE,
  PEAK_RATE,
  PEAK_START_WEEKDAY,
  PREMIUM_DISCOUNT,
} from "./clubRules";
import { isWeekend } from "./time";

export interface PriceBreakdown {
  lines: { hour: number; peak: boolean; rate: number }[];
  courtPrice: number;
  discount: number;
  guestFee: { guests: number; perGuest: number; amount: number };
  total: number;
}

export function isPeakHour(date: string, hour: number): boolean {
  if (isWeekend(date)) return true;
  return hour >= PEAK_START_WEEKDAY;
}

/**
 * Price a booking hour by hour; premium members get their discount on the court price.
 * Guest fees are a flat amount per guest per booking and are never discounted.
 */
export function priceBooking(
  tier: Tier,
  court: Court,
  date: string,
  startHour: number,
  hours: number,
  guests = 0,
): PriceBreakdown {
  const lines = [];
  for (let h = startHour; h < startHour + hours; h++) {
    const peak = isPeakHour(date, h);
    const rate = (peak ? PEAK_RATE : OFF_PEAK_RATE) + (court.indoor ? INDOOR_SURCHARGE : 0);
    lines.push({ hour: h, peak, rate });
  }
  const courtPrice = lines.reduce((sum, l) => sum + l.rate, 0);
  const discount = tier === "premium" ? round2(courtPrice * PREMIUM_DISCOUNT) : 0;
  const guestFee = { guests, perGuest: GUEST_FEE, amount: round2(guests * GUEST_FEE) };
  return { lines, courtPrice, discount, guestFee, total: round2(courtPrice - discount + guestFee.amount) };
}

export const round2 = (n: number) => Math.round(n * 100) / 100;
