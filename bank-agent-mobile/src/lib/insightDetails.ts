import type { ProactiveInsightDetail } from './types';

export function parseInsightDetail(detail: string | null): ProactiveInsightDetail {
  if (!detail) return {};
  try {
    const parsed = JSON.parse(detail) as unknown;
    return parsed && typeof parsed === 'object' && !Array.isArray(parsed)
      ? parsed as ProactiveInsightDetail
      : {};
  } catch {
    return {};
  }
}

export function formatMoney(value: number | undefined, currency: string): string {
  return value === undefined || !Number.isFinite(value) ? '—' : `${value.toFixed(2)} ${currency}`;
}

export function formatAmounts(amounts: Record<string, number> | undefined): string {
  if (!amounts) return '—';
  const entries = Object.entries(amounts);
  return entries.length ? entries.map(([currency, value]) => formatMoney(value, currency)).join(', ') : '—';
}

export function formatPercent(value: number | undefined): string {
  if (value === undefined || !Number.isFinite(value)) return '—';
  return `${value > 0 ? '+' : ''}${value.toFixed(2)}%`;
}
