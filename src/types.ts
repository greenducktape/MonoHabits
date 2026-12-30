export interface Habit {
  id: number;
  title: string;
  frequency: string;
  completed: boolean;
  status?: 'completed' | 'skipped' | 'partial' | 'slipped' | null;
  archived: boolean;
  kind?: 'build' | 'avoid';
  goal?: number | null;
  unit?: string | null;
  value?: number | null;
  outcome?: 'done' | 'missed' | 'skipped' | 'off';
  /** false on days before the habit existed */
  started?: boolean;
  /** 'week' = goal (build) or max (avoid) per ISO week */
  period?: 'day' | 'week';
  options?: string[];
  variant?: string | null;
  week_amount?: number | null;
  week_done?: boolean | null;
}

export interface StatData {
  heatmap: { date: string; count: number; total: number }[];
  totalHabits: number;
  activeHabitsPerMonth?: { month: string; count: number }[];
  completionRate?: number;
  currentStreak?: number;
}
