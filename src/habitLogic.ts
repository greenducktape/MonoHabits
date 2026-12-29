// One set of rules for "how did a day go", shared by Today, the heatmap,
// day detail, friends and stats — so every screen shows the same numbers.
//
// A habit COUNTS on a day when:
//   • the day is inside its lifetime (start = earliest of creation / first record,
//     end = when it was archived, or its last record if later), and
//   • it is scheduled that weekday, or it has a record that day anyway, and
//   • it was not skipped that day.
// It is DONE when:
//   • build habit  → record status 'completed' (numeric: value reached the goal)
//   • avoid habit  → no slip recorded that day (clean by default)

export type HabitKind = 'build' | 'avoid';

export interface HabitRow {
  id: number;
  frequency?: string | null;
  kind?: string | null;
  goal?: number | null;
  archived?: number | boolean | null;
  archived_at?: string | null;
  created_at?: string | Date | null;
  revived_at?: string | null;
}

export interface RecordRow {
  habit_id: number;
  date: string;
  status: string | null;
  value?: number | null;
}

export type Outcome = 'done' | 'missed' | 'skipped' | 'off';

export const dateOnly = (v: unknown): string | null => {
  if (!v) return null;
  if (v instanceof Date) return isNaN(v.getTime()) ? null : v.toISOString().slice(0, 10);
  const s = String(v);
  return /^\d{4}-\d{2}-\d{2}/.test(s) ? s.slice(0, 10) : null;
};

export const kindOf = (h: { kind?: string | null }): HabitKind => (h.kind === 'avoid' ? 'avoid' : 'build');

/** ISO weekday 1 = Mon … 7 = Sun for a YYYY-MM-DD date. */
export const isoWeekday = (date: string) => {
  const d = new Date(`${date}T00:00:00Z`).getUTCDay();
  return d === 0 ? 7 : d;
};

export const isScheduled = (frequency: unknown, date: string): boolean => {
  if (typeof frequency !== 'string' || !frequency.startsWith('weekly:')) return true;
  return frequency.slice(7).split(',').map(Number).includes(isoWeekday(date));
};

/** Default goal: build habits are done at 1 (one page counts); avoid habits allow 0. */
export const goalOf = (h: { kind?: string | null; goal?: number | null }) => {
  const g = Number(h.goal);
  if (Number.isFinite(g) && h.goal !== null && h.goal !== undefined) return g;
  return kindOf(h) === 'avoid' ? 0 : 1;
};

/** Record status implied by a numeric value. */
export const statusForValue = (h: { kind?: string | null; goal?: number | null }, value: number): string | null => {
  if (kindOf(h) === 'avoid') return value > goalOf(h) ? 'slipped' : 'completed';
  if (value <= 0) return null;
  return value >= goalOf(h) ? 'completed' : 'partial';
};

export interface Lifetime { start: string | null; end: string | null }

/** Lifetime of each habit from its row and its records. */
export const lifetimes = (habits: HabitRow[], records: RecordRow[]): Map<number, Lifetime> => {
  const first = new Map<number, string>();
  const last = new Map<number, string>();
  for (const r of records) {
    const d = String(r.date).slice(0, 10);
    const id = Number(r.habit_id);
    if (!first.has(id) || d < first.get(id)!) first.set(id, d);
    if (!last.has(id) || d > last.get(id)!) last.set(id, d);
  }
  const out = new Map<number, Lifetime>();
  for (const h of habits) {
    const id = Number(h.id);
    const created = dateOnly(h.created_at);
    const f = first.get(id) ?? null;
    const start = [created, f].filter(Boolean).sort()[0] ?? null;
    let end: string | null = null;
    if (Number(h.archived) === 1 || h.archived === true) {
      end = [dateOnly(h.archived_at), last.get(id) ?? null].filter(Boolean).sort().pop() ?? start;
    }
    out.set(id, { start, end });
  }
  return out;
};

export const inLifetime = (lt: Lifetime | undefined, date: string) =>
  !!lt && (!lt.start || lt.start <= date) && (!lt.end || date <= lt.end);

/** Outcome of one habit on one day. */
export const outcome = (h: HabitRow, rec: RecordRow | undefined, date: string, lt: Lifetime | undefined): Outcome => {
  if (!inLifetime(lt, date)) return 'off';
  if (rec?.status === 'skipped') return 'skipped';
  if (!rec && !isScheduled(h.frequency, date)) return 'off';
  if (kindOf(h) === 'avoid') return rec?.status === 'slipped' ? 'missed' : 'done';
  return rec?.status === 'completed' ? 'done' : 'missed';
};

export interface DaySummary { date: string; count: number; total: number }

/**
 * Per-day done/total for every day that has at least one record ("tracked" days),
 * using the shared rules above. Avoid habits count as done on tracked days without a slip.
 */
export const summarizeDays = (habits: HabitRow[], records: RecordRow[], lt = lifetimes(habits, records)): DaySummary[] => {
  const byDate = new Map<string, Map<number, RecordRow>>();
  for (const r of records) {
    const d = String(r.date).slice(0, 10);
    if (!byDate.has(d)) byDate.set(d, new Map());
    byDate.get(d)!.set(Number(r.habit_id), r);
  }
  const days: DaySummary[] = [];
  for (const [date, recs] of [...byDate.entries()].sort(([a], [b]) => a.localeCompare(b))) {
    let count = 0, total = 0;
    for (const h of habits) {
      const o = outcome(h, recs.get(Number(h.id)), date, lt.get(Number(h.id)));
      if (o === 'done') { count++; total++; } else if (o === 'missed') total++;
    }
    days.push({ date, count, total });
  }
  return days;
};

/**
 * Habits that have gone quiet: no record and no creation/revival in the 30 days
 * before the user's latest activity. These are archived automatically.
 * Avoid habits are never auto-archived (a clean streak has no records).
 */
export const inactiveHabitIds = (habits: HabitRow[], records: RecordRow[], days = 30): number[] => {
  if (records.length === 0) return [];
  const latest = records.reduce((m, r) => (String(r.date) > m ? String(r.date).slice(0, 10) : m), '');
  const threshold = new Date(new Date(`${latest}T00:00:00Z`).getTime() - days * 86400000).toISOString().slice(0, 10);
  const lastRec = new Map<number, string>();
  for (const r of records) {
    const id = Number(r.habit_id), d = String(r.date).slice(0, 10);
    if (!lastRec.has(id) || d > lastRec.get(id)!) lastRec.set(id, d);
  }
  return habits
    .filter(h => !(Number(h.archived) === 1 || h.archived === true) && kindOf(h) === 'build')
    .filter(h => {
      const lastActivity = [lastRec.get(Number(h.id)), dateOnly(h.created_at), dateOnly(h.revived_at)]
        .filter(Boolean).sort().pop();
      return !!lastActivity && lastActivity < threshold;
    })
    .map(h => Number(h.id));
};
