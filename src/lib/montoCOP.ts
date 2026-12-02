// Lee un monto escrito a mano por una persona en Colombia.
// En Colombia el punto separa los miles ("67.800" = 67800) y la coma separa los decimales
// ("1.234,50" = 1234.5). Un campo <input type="number"> o parseFloat leen "67.800" como 67,8:
// por eso los montos en pesos que se escriben a mano deben pasar por esta función.
// Devuelve NaN si el texto no es un monto válido. Un valor con signo "-" sale negativo
// para que quien llame lo rechace.
export function parseMontoCOP(texto: string): number {
  const t = (texto ?? '').trim()
  if (!t) return NaN
  const negativo = t.startsWith('-')
  const limpio = t.replace(/[^\d,]/g, '')
  if (!/\d/.test(limpio)) return NaN
  const partes = limpio.split(',')
  if (partes.length > 2) return NaN
  const n = Number(partes[1] !== undefined ? `${partes[0] || '0'}.${partes[1]}` : partes[0])
  if (!Number.isFinite(n)) return NaN
  return negativo ? -n : n
}
