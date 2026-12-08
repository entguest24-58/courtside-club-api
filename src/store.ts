export type Tier = "standard" | "premium";

export interface Member {
  id: string;
  name: string;
  email: string;
  tier: Tier;
  createdAt: string;
}

export interface Court {
  id: string;
  name: string;
  indoor: boolean;
}

export interface Booking {
  id: string;
  memberId: string;
  courtId: string;
  date: string; // YYYY-MM-DD (club local time)
  startHour: number; // 0-23
  hours: number;
  guests: number; // 0-3
  price: number; // in pounds, court price after discount plus guest fees and floodlights
  status: "confirmed" | "cancelled";
  refund?: number;
  createdAt: string;
  cancelledAt?: string;
}

let seq = 0;
export const nextId = (prefix: string) => `${prefix}_${(++seq).toString().padStart(4, "0")}`;

export const members = new Map<string, Member>();
export const bookings = new Map<string, Booking>();
export const courts = new Map<string, Court>([
  ["court_1", { id: "court_1", name: "Court 1", indoor: false }],
  ["court_2", { id: "court_2", name: "Court 2", indoor: false }],
  ["court_3", { id: "court_3", name: "Court 3", indoor: false }],
  ["court_4", { id: "court_4", name: "Court 4 (indoor)", indoor: true }],
]);
