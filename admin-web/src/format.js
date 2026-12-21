const compact = new Intl.NumberFormat('en', { notation: 'compact', maximumFractionDigits: 1 });
const full = new Intl.NumberFormat('en');

export const number = (value) => (value >= 10_000 ? compact.format(value) : full.format(value));
export const plural = (count, word) => `${full.format(count)} ${word}${count === 1 ? '' : 's'}`;
export const percent = (part, whole) => (whole ? `${Math.round((part / whole) * 100)}%` : '0%');
export const date = (value) => (value ? new Date(value).toLocaleDateString(undefined, { dateStyle: 'medium' }) : '');
export const dateTime = (value) => (value ? new Date(value).toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'short' }) : '');
// Daily metrics are UTC days.
export const day = (value) => new Date(value).toLocaleDateString(undefined, { day: 'numeric', month: 'short', timeZone: 'UTC' });
export const words = (value) => { const text = String(value).replaceAll('_', ' '); return text[0].toUpperCase() + text.slice(1); };

/** A round axis maximum with an even midpoint, never below 4. */
export function axisMaximum(values) {
  const highest = Math.max(4, ...values);
  const step = 10 ** Math.floor(Math.log10(highest));
  return [1, 2, 4, 6, 8, 10].map((factor) => factor * step).find((candidate) => candidate >= highest && candidate % 2 === 0);
}
