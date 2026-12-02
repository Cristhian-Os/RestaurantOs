// Prueba de la lectura de montos en pesos. Correr con:  node src/lib/montoCOP.test.ts
import assert from 'node:assert/strict'
import { parseMontoCOP } from './montoCOP.ts'

// El caso que falló en producción: puntos de miles
assert.equal(parseMontoCOP('67.800'), 67800)
assert.equal(parseMontoCOP('13.000'), 13000)
assert.equal(parseMontoCOP('90.000'), 90000)
assert.equal(parseMontoCOP('1.234.567'), 1234567)

// Sin puntos
assert.equal(parseMontoCOP('67800'), 67800)
assert.equal(parseMontoCOP('90'), 90)
assert.equal(parseMontoCOP('0'), 0)

// Coma = decimales
assert.equal(parseMontoCOP('67,5'), 67.5)
assert.equal(parseMontoCOP('1.234,50'), 1234.5)
assert.equal(parseMontoCOP(',5'), 0.5)
assert.equal(parseMontoCOP('5,'), 5)

// Símbolos y espacios sobrantes
assert.equal(parseMontoCOP('$ 67.800'), 67800)
assert.equal(parseMontoCOP('  13.000  '), 13000)

// Inválidos
assert.ok(Number.isNaN(parseMontoCOP('')))
assert.ok(Number.isNaN(parseMontoCOP('   ')))
assert.ok(Number.isNaN(parseMontoCOP('abc')))
assert.ok(Number.isNaN(parseMontoCOP(',')))
assert.ok(Number.isNaN(parseMontoCOP('1,2,3')))

// Negativos: salen negativos para que el formulario los rechace
assert.equal(parseMontoCOP('-5.000'), -5000)

console.log('montoCOP: todas las pruebas pasaron')
