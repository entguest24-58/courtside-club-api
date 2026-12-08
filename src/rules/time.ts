/** Start of a booking as a Date. Club local time is treated as UTC. */
export function bookingStart(date: string, startHour: number): Date {
  return new Date(`${date}T${String(startHour).padStart(2, "0")}:00:00Z`);
}

export function isWeekend(date: string): boolean {
  const day = new Date(`${date}T00:00:00Z`).getUTCDay();
  return day === 0 || day === 6;
}

/** Month of a YYYY-MM-DD date, 1-12. */
export function monthOf(date: string): number {
  return new Date(`${date}T00:00:00Z`).getUTCMonth() + 1;
}

export function hoursBetween(from: Date, to: Date): number {
  return (to.getTime() - from.getTime()) / 3_600_000;
}
