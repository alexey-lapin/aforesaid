/** In powers of ten, like the Finder: 486273806 → 486 MB */
export function size(bytes: number): string {
  if (bytes < 1000) return `${bytes} bytes`
  const units = ['kB', 'MB', 'GB', 'TB']
  let value = bytes
  let unit = -1
  while (value >= 999.5 && unit < units.length - 1) {
    value /= 1000
    unit++
  }
  return `${unit >= 2 && value < 100 ? value.toFixed(1) : Math.round(value)} ${units[unit]}`
}
