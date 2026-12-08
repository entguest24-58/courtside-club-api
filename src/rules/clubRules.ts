/** Club-wide constants. Times are club local time. */
export const OPENING_HOUR = 7; // first booking can start at 07:00
export const CLOSING_HOUR = 22; // every booking must end by 22:00
export const MIN_HOURS = 1;
export const MAX_HOURS = 2;

export const OFF_PEAK_RATE = 20; // pounds per court hour
export const PEAK_RATE = 28; // pounds per court hour
export const INDOOR_SURCHARGE = 5; // pounds per hour on indoor courts
export const PEAK_START_WEEKDAY = 17; // Mon-Fri from 17:00; Sat and Sun are peak all day

export const PREMIUM_DISCOUNT = 0.2; // 20% off the court price (never applies to guest fees)

export const FLOODLIGHT_FEE = 4; // pounds per booked hour on outdoor courts (never discounted)
// Months with a floodlight charge (November to February) and the hour it starts, peak or off-peak.
// It gets dark earlier in December and January, so the charge starts at 16:00 then.
export const FLOODLIGHT_START_HOUR_BY_MONTH: Record<number, number> = { 11: 17, 12: 16, 1: 16, 2: 17 };

export const MAX_GUESTS = 3; // guests a member can bring on one booking
export const GUEST_FEE = 6; // pounds per guest per booking

export const BOOKING_WINDOW_DAYS = { standard: 7, premium: 14 } as const;
export const MAX_UPCOMING_BOOKINGS = { standard: 2, premium: 4 } as const;

export const FULL_REFUND_NOTICE_HOURS = 48; // cancel at least this long before start for a full refund
export const LATE_CANCEL_REFUND = 0.5; // later than that: half the price back
