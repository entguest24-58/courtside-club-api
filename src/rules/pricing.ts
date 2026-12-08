import { Court, Tier } from "../store";
import {
  FLOODLIGHT_FEE,
  FLOODLIGHT_START_HOUR_BY_MONTH,
  GUEST_FEE,
  INDOOR_SURCHARGE,
  OFF_PEAK_RATE,
  PEAK_RATE,
  PEAK_START_WEEKDAY,
  PREMIUM_DISCOUNT,
} from "./clubRules";
import { isWeekend, monthOf } from "./time";

export interface PriceBreakdown {
  lines: { hour: number; peak: boolean; rate: number; floodlight: number }[];
  courtPrice: number;
  discount: number;
  guestFee: { guests: number; perGuest: number; amount: number };
  floodlights: { label: "Floodlights"; hours: number; perHour: number; amount: number };
  total: number;
}

export function isPeakHour(date: string, hour: number): boolean {
  if (isWeekend(date)) return true;
  return hour >= PEAK_START_WEEKDAY;
}

/**
 * Outdoor courts pay for floodlights November to February: from 16:00 in December and January,
 * from 17:00 in November and February.
 */
export function floodlightFee(court: Court, date: string, hour: number): number {
  if (court.indoor) return 0;
  const startHour = FLOODLIGHT_START_HOUR_BY_MONTH[monthOf(date)];
  if (startHour === undefined) return 0;
  return hour >= startHour ? FLOODLIGHT_FEE : 0;
}

/**
 * Price a booking hour by hour; premium members get their discount on the court price.
 * Guest fees (flat per guest per booking) and floodlight charges are never discounted.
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
    lines.push({ hour: h, peak, rate, floodlight: floodlightFee(court, date, h) });
  }
  const courtPrice = lines.reduce((sum, l) => sum + l.rate, 0);
  const discount = tier === "premium" ? round2(courtPrice * PREMIUM_DISCOUNT) : 0;
  const guestFee = { guests, perGuest: GUEST_FEE, amount: round2(guests * GUEST_FEE) };
  const litHours = lines.filter((l) => l.floodlight > 0).length;
  const floodlights = {
    label: "Floodlights" as const,
    hours: litHours,
    perHour: FLOODLIGHT_FEE,
    amount: round2(lines.reduce((sum, l) => sum + l.floodlight, 0)),
  };
  const total = round2(courtPrice - discount + guestFee.amount + floodlights.amount);
  return { lines, courtPrice, discount, guestFee, floodlights, total };
}

export const round2 = (n: number) => Math.round(n * 100) / 100;
