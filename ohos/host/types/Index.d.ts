export const start: (wake: () => void,
  receive: (kind: number, id: bigint, name: string, method: string, data: Uint8Array) => void) => number
export const attach: (id: bigint, syncEditor: (focus: number, text: string | null, start: number,
  end: number, reset: boolean, x: number, y: number, height: number, options: number) => void,
  read: () => string, write: (text: string) => void) => void
export const detach: () => void
export const frame: (width: number, height: number, scale: number, traits: number) => number
export const event: (kind: number, x: number, y: number, dx: number, dy: number) => boolean
export const edit: (text: string, start: number, end: number, markStart: number, markEnd: number) => void
export const key: (name: string, flags: number) => boolean
export const deliver: (kind: number, id: bigint, name: string, message: string, payload: Uint8Array) => void
