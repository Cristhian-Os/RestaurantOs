/**
 * EditOrderModal.tsx — Editar los productos de un pedido (caja).
 * Cada producto se reabre en el mismo constructor con el que se armó el pedido
 * (DishOptionsModal), precargado con su cantidad, tamaño, sabores, queso/helado,
 * toppings y comentario. Guardar actualiza ESA línea del pedido (no crea otra)
 * vía editar_items_pedido; el servidor recalcula los precios.
 * También permite AGREGAR productos nuevos (editar_y_agregar_items_pedido), salvo en pedidos ya pagados.
 */
import { useEffect, useMemo, useRef, useState } from 'react'
import { AnimatePresence } from 'framer-motion'
import { Modal } from '../ui/Modal'
import { Button } from '../ui/Button'
import message from 'antd/es/message'
import { supabase } from '../../services/supabaseClient'
import { inventoryService } from '../../services/inventoryService'
import { useMenuConfig } from '../../hooks/useMenuConfig'
import { useMenuHorario } from '../../hooks/useMenuHorario'
import { lineNotes } from '../../services/menuOptions'
import { DishOptionsModal, needsCustomization, type BuilderResult } from './OrderFlow'
import type { Dish, ItemSel } from '../../types'
import type { RecetaShortage } from '../../types/inventory'

export interface OrderItemRow {
  id:        string | null
  name:      string
  price:     number
  quantity:  number
  notes?:    string | null
  size?:     string | null
  toppings?: string[] | null
  sel?:      ItemSel | null
  cancelled?: boolean
}

interface Line {
  idx:       number          // posición de la línea en el pedido original
  dishId:    string | null
  name:      string
  quantity:  number
  unitPrice: number
  notes:     string | null
  size:      string | null
  toppings:  string[]
  sel:       ItemSel | null
  isNew?:    boolean         // producto agregado en esta edición (idx negativo, aún no existe en el pedido)
}

const fmt = (n: number) => '$' + Math.round(n).toLocaleString('es-CO')

export function EditOrderModal({ order, onClose, onSaved }: {
  order:   { id: string; items: OrderItemRow[]; paid_at: string | null; total: number }
  onClose: () => void
  onSaved: () => void
}) {
  const menu = useMenuConfig()
  const [dishes, setDishes]       = useState<Record<string, Dish>>({})
  const [shortages, setShortages] = useState<RecetaShortage[]>([])
  const [editing, setEditing]     = useState<number | null>(null)
  const [picking, setPicking]     = useState(false)             // lista para elegir un producto nuevo
  const [search, setSearch]       = useState('')
  const [allDishes, setAllDishes] = useState<Dish[]>([])
  const [miRid, setMiRid]         = useState<string | null>(null)
  const [adding, setAdding]       = useState<Dish | null>(null)  // producto nuevo en el constructor
  const nextNew = useRef(-1)
  const [saving, setSaving]       = useState(false)
  const [lines, setLines] = useState<Line[]>(() => order.items
    .map((it, idx) => ({
      idx, dishId: it.id, name: it.name, quantity: it.quantity, unitPrice: Number(it.price),
      notes: it.notes ?? null, size: it.size ?? null, toppings: it.toppings ?? [], sel: it.sel ?? null,
      cancelled: !!it.cancelled,
    }))
    .filter(l => !l.cancelled))

  useEffect(() => {
    const ids = [...new Set(order.items.map(i => i.id).filter((x): x is string => !!x))]
    if (ids.length) {
      supabase.from('dishes').select('*').in('id', ids)
        .then(({ data }) => setDishes(prev => ({ ...prev, ...Object.fromEntries((data ?? []).map((d: Dish) => [d.id, d])) })))
    }
    inventoryService.getRecetaShortages().then(setShortages).catch(() => {})
  }, [order.items])

  // Productos disponibles (mismo filtro y menú por horario que al crear un pedido)
  useEffect(() => {
    supabase.from('dishes').select('*').eq('available', true).neq('availability_status', 'discontinued')
      .order('sort_order').order('name').then(({ data }) => setAllDishes(data ?? []))
    supabase.rpc('current_restaurant_id').then(({ data }) => setMiRid(typeof data === 'string' ? data : null))
  }, [])
  const horario = useMenuHorario(miRid, 'personal')
  const pickable = useMemo(() => {
    const q = search.trim().toLowerCase()
    return horario.aplicar(allDishes).filter(d => !q || d.name.toLowerCase().includes(q))
  }, [horario.aplicar, allDishes, search])

  const total = lines.reduce((s, l) => s + l.unitPrice * l.quantity, 0)
  const line  = lines.find(l => l.idx === editing)
  const dish  = line?.dishId ? dishes[line.dishId] : undefined

  // Líneas creadas antes de que el pedido guardara la selección: se abre el
  // constructor con lo que se pueda (tamaño/comentario) y se muestra lo que
  // decía el pedido original para volver a marcarlo.
  const initialFor = (l: Line, d: Dish) => l.sel
    ? { qty: l.quantity, sel: l.sel }
    : needsCustomization(d)
      ? { qty: l.quantity, sel: l.size ? { size: l.size } : undefined, previousNotes: l.notes }
      : { qty: l.quantity, sel: { comment: l.notes ?? '' } }

  const applyEdit = (r: BuilderResult) => {
    setLines(prev => prev.map(l => l.idx === editing ? {
      ...l, quantity: r.qty, unitPrice: r.unitPrice, size: r.size, toppings: r.toppings, sel: r.sel,
      notes: lineNotes(r.optsText, r.comment) || null,
    } : l))
    setEditing(null)
  }

  const addNew = (rs: BuilderResult[]) => {
    const d = adding
    if (!d) return
    setDishes(prev => ({ ...prev, [d.id]: d }))
    setLines(prev => [...prev, ...rs.map(r => ({
      idx: nextNew.current--, dishId: d.id, name: d.name, quantity: r.qty, unitPrice: r.unitPrice,
      notes: lineNotes(r.optsText, r.comment) || null, size: r.size, toppings: r.toppings, sel: r.sel, isNew: true,
    }))])
    setAdding(null)
  }

  const setQty = (idx: number, q: number) =>
    setLines(prev => prev.map(l => l.idx === idx ? { ...l, quantity: Math.min(50, Math.max(1, q)) } : l))

  const save = async () => {
    if (lines.length === 0) { message.warning('El pedido debe tener al menos un producto. Si ya no quieren nada, cancela el pedido.'); return }
    setSaving(true)
    const existentes = lines.filter(l => !l.isNew)
      .map(l => ({ idx: l.idx, quantity: l.quantity, size: l.size, toppings: l.toppings, notes: l.notes, sel: l.sel }))
    const nuevos = lines.filter(l => l.isNew)
      .map(l => ({ id: l.dishId, quantity: l.quantity, size: l.size, toppings: l.toppings, notes: l.notes, sel: l.sel }))
    const { error } = nuevos.length > 0
      ? await supabase.rpc('editar_y_agregar_items_pedido', { p_order_id: order.id, p_items: existentes, p_nuevos: nuevos })
      : await supabase.rpc('editar_items_pedido', { p_order_id: order.id, p_items: existentes })
    setSaving(false)
    if (error) { message.error(error.message); return }
    message.success('Pedido actualizado')
    onSaved()
  }

    return (
    <>
      <Modal open onClose={() => !saving && onClose()} title="Editar pedido"
        footer={<>
          <Button variant="secondary" onClick={onClose} disabled={saving}>Cancelar</Button>
          <Button onClick={save} loading={saving}>{saving ? 'Guardando...' : 'Guardar cambios'}</Button>
        </>}>
        <div>
          <p style={{ margin: '0 0 1rem', fontSize: '0.8125rem', color: 'var(--w-text-3)' }}>
            Toca <b>Editar</b> en un producto para cambiar cantidad, tamaño, sabores, toppings o comentario, o <b>Agregar producto</b> para sumar otro.
          </p>
          {order.paid_at && (
            <p style={{ margin: '0 0 1rem', fontSize: '0.8125rem', fontWeight: 600, color: 'var(--w-warning-text)', background: 'var(--w-warning-bg)', borderRadius: 'var(--w-r-md)', padding: '0.625rem 0.75rem' }}>
              Este pedido ya está pagado: puedes cambiar opciones que no muevan el total (ej. el sabor). Si cambia el precio, cancélalo y crea uno nuevo.
            </p>
          )}

          {lines.length === 0 ? (
            <p style={{ color: 'var(--w-text-3)', textAlign: 'center', padding: '1.5rem 0' }}>Sin productos</p>
          ) : (
            <div style={{ display: 'flex', flexDirection: 'column', gap: '0.625rem', marginBottom: '1.25rem' }}>
              {lines.map(l => {
                const d = l.dishId ? dishes[l.dishId] : undefined
                return (
                  <div key={l.idx} style={{ background: 'var(--w-surface-sunken)', borderRadius: 'var(--w-r-md)', padding: '0.75rem' }}>
                    <div style={{ display: 'flex', justifyContent: 'space-between', gap: '0.75rem', alignItems: 'flex-start' }}>
                      <div style={{ minWidth: 0 }}>
                        <p style={{ margin: 0, fontWeight: 700, color: 'var(--w-text)' }}>{l.quantity}× {l.name}</p>
                        {l.notes && <p style={{ margin: '0.125rem 0 0', fontSize: '0.8125rem', color: 'var(--w-text-3)' }}>{l.notes}</p>}
                      </div>
                      <span style={{ fontWeight: 700, color: 'var(--w-text)', whiteSpace: 'nowrap' }}>{fmt(l.unitPrice * l.quantity)}</span>
                    </div>
                    <div style={{ display: 'flex', gap: '0.5rem', marginTop: '0.625rem', alignItems: 'center' }}>
                      {d ? (
                        <Button variant="secondary" className="flex-1" onClick={() => setEditing(l.idx)}>Editar</Button>
                      ) : l.dishId ? (
                        <span style={{ flex: 1, fontSize: '0.8125rem', color: 'var(--w-text-3)' }}>Cargando…</span>
                      ) : (
                        <div style={{ flex: 1, display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
                          <Button variant="secondary" aria-label="Quitar uno" onClick={() => setQty(l.idx, l.quantity - 1)}>−</Button>
                          <span style={{ minWidth: 24, textAlign: 'center', fontWeight: 700, color: 'var(--w-text)' }}>{l.quantity}</span>
                          <Button aria-label="Agregar uno" onClick={() => setQty(l.idx, l.quantity + 1)}>+</Button>
                        </div>
                      )}
                      <Button variant="danger" onClick={() => setLines(prev => prev.filter(x => x.idx !== l.idx))}>Quitar</Button>
                    </div>
                  </div>
                )
              })}
            </div>
          )}

          {!order.paid_at && (
            <Button variant="secondary" className="w-full" onClick={() => { setSearch(''); setPicking(true) }} style={{ marginBottom: '1.25rem' }}>
              + Agregar producto
            </Button>
          )}

          <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'baseline', padding: '0.875rem 1rem', borderRadius: 'var(--w-r-md)', background: 'var(--w-surface-sunken)', marginBottom: '0.5rem' }}>
            <span style={{ fontSize: '0.875rem', color: 'var(--w-text-3)' }}>
              Total nuevo {Math.round(total) !== Math.round(order.total) && <span>(antes {fmt(order.total)})</span>}
            </span>
            <span style={{ fontSize: '1.5rem', fontWeight: 700, color: 'var(--w-accent)' }}>{fmt(total)}</span>
          </div>

        </div>
      </Modal>

      <Modal open={picking} onClose={() => setPicking(false)} title="Agregar producto"
        footer={<Button variant="secondary" onClick={() => setPicking(false)}>Cerrar</Button>}>
        <input
          value={search} onChange={e => setSearch(e.target.value)} placeholder="Buscar producto…" aria-label="Buscar producto"
          style={{ width: '100%', marginBottom: '0.75rem', padding: '0.625rem 0.75rem', borderRadius: 'var(--w-r-md)', border: '1px solid var(--w-border)', background: 'var(--w-surface)', color: 'var(--w-text)' }}
        />
        {pickable.length === 0 ? (
          <p style={{ color: 'var(--w-text-3)', textAlign: 'center', padding: '1.5rem 0' }}>No hay productos para mostrar</p>
        ) : (
          <div style={{ display: 'flex', flexDirection: 'column', gap: '0.5rem' }}>
            {pickable.map(d => (
              <button key={d.id} type="button" onClick={() => { setPicking(false); setAdding(d) }}
                style={{ display: 'flex', justifyContent: 'space-between', gap: '0.75rem', textAlign: 'left', background: 'var(--w-surface-sunken)', borderRadius: 'var(--w-r-md)', padding: '0.75rem', border: 'none', cursor: 'pointer', color: 'var(--w-text)' }}>
                <span style={{ fontWeight: 600 }}>{d.name}</span>
                <span style={{ color: 'var(--w-text-3)', whiteSpace: 'nowrap' }}>{fmt(Number(d.price))}</span>
              </button>
            ))}
          </div>
        )}
      </Modal>

      <AnimatePresence>
        {adding && (
          <DishOptionsModal
            dish={adding}
            menu={menu}
            shortages={shortages.filter(s => s.producto_id === adding.id)}
            confirmLabel="Agregar"
            onConfirm={r => addNew([r])}
            onConfirmMany={addNew}
            onClose={() => setAdding(null)}
          />
        )}
        {line && dish && (
          <DishOptionsModal
            dish={dish}
            menu={menu}
            shortages={shortages.filter(s => s.producto_id === dish.id)}
            initial={initialFor(line, dish)}
            confirmLabel="Guardar"
            onConfirm={applyEdit}
            onClose={() => setEditing(null)}
          />
        )}
      </AnimatePresence>
    </>
  )
}
