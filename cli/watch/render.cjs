'use strict'

// Only the watch copy uses MoonBit's C backend. Keep the compiler's own lowering of
// generics, traits, closures and reference counting, including platform-specific cfg.
const fs = require('node:fs')
const path = require('node:path')
const { randomBytes, createHash } = require('node:crypto')
const { spawnSync } = require('node:child_process')
const os = require('node:os')
const home = process.env.MOON_HOME || path.join(os.homedir(), '.moon')
const read = file => fs.readFileSync(file, 'utf8')
const nonce = () => randomBytes(16).toString('hex')
const hash = text => createHash('sha256').update(text).digest('hex')
const get = (args, key) => args[args.indexOf(key) + 1]
const writeJSON = (file, value) => fs.writeFileSync(file, JSON.stringify(value))
const load = file => JSON.parse(read(file))
const layoutLimit = 1 << 22 // moonbit.h: regular object layout_index

function modulePrefix(name) {
  return name.split('/').map(part => {
    const encoded = part.replace(/_|[^a-zA-Z0-9]/g, c => c === '_' ? '__' : '_' + c.charCodeAt(0).toString(16))
    return encoded.length + encoded
  }).join('')
}

// C emitted by moonc has a declaration section, then static data, functions,
// moonbit_init and main. Only definitions at column zero are entry points.
function unit(source, name) {
  const init = source.indexOf('\nvoid moonbit_init() {')
  const layout = /static uint32_t const moonbit_layout_table_data\[(\d+)\]/.exec(source)
  const definitions = /^static ([\w *]+) (_M0\w+)\(([^;{}]*)\) \{/gm
  const first = definitions.exec(source)
  if (!first || !layout || init < first.index || layout.index > first.index) {
    throw Error('当前 moonc 的 C 输出格式不支持 Render 热替换')
  }
  const data = source.slice(0, first.index)
  const prefixes = name.split(',').map(modulePrefix)
  const prefix = prefixes[0]
  const application = new RegExp('^_M0[IFM]P\\d+(?:' + prefixes.join('|') + ')')
  const functions = []
  const slots = new Map()
  let match = first
  do {
    const [, result, symbol, parameters] = match
    const start = definitions.lastIndex
    const end = source.indexOf('\n}', start)
    if (end < 0 || end >= init) throw Error(`无法识别 ${symbol} 的函数边界`)
    const args = parameters.match(/\b_M0L\w+/g) || []
    const type = result + '(' + parameters.replace(/\b_M0L\w+/g, '').replace(/\s+/g, '') + ')'
    const local = application.test(symbol) && !symbol.includes(prefix + '7mbwatch')
    // Anonymous functions have a generation-specific capture layout. They are
    // always emitted together with the code that constructs their environment.
    if (local && !/C\d+l\d+|N\d+\w+S\d+/.test(symbol)) slots.set(symbol, type)
    functions.push({ symbol, local, start, end, args, result, type })
    definitions.lastIndex = end + 2
  } while ((match = definitions.exec(source)) && match.index < init)
  const globals = new Map()
  for (const [, type, key] of data.matchAll(/^static ([\w *]+) (_M0\w+);$/gm)) {
    if (!/N\d+\w+S\d+/.test(key)) globals.set(key, type)
  }
  const ffi = new Set()
  const prototypes = data.slice(data.search(/^static [\w *]+ _M0\w+\(/m))
  for (const [, key] of prototypes.matchAll(/^(?!static |struct |typedef |return )(?:\w+[ *]+)+(\w+)\([^;{}]*\);/gm)) ffi.add(key)
  return { data, functions, slots, globals, ffi, layouts: Number(layout[1]), init: source.slice(init) }
}

function runtimeSymbols(data) {
  const result = new Set(['moonbit_incref_cycle_free', 'moonbit_decref_cycle_free', 'moonbit_possible_root'])
  for (const part of [data, ...['moonbit.h', 'moonbit_runtime.h'].map(file => read(path.join(home, 'include', file)))]) {
    for (const [, name] of part.matchAll(/^MOONBIT_EXPORT\s+(?:\w+[ *\n]+)+(moonbit_\w+)\s*[;(]/gm)) {
      // The C preamble declares the legacy getter even when the runtime
      // only provides moonbit_rt_get_cli_args through the env package.
      if (name !== 'moonbit_get_cli_args') result.add(name)
    }
  }
  return [...result]
}

function forward(fn, target) {
  return `${fn.result === 'void' ? '' : 'return '}(*(__typeof__(&${fn.symbol}))${target})(${fn.args.join(', ')});`
}

function host(source, name) {
  const u = unit(source, name)
  const symbols = [...new Set([...runtimeSymbols(u.data), ...u.ffi, ...u.globals.keys()])]
  const imports = new Map()
  for (const fn of u.functions) {
    if (!fn.local && !/C\d+l\d+/.test(fn.symbol)) imports.set(fn.symbol, [symbols.push(fn.symbol) - 1, fn.type])
  }
  const slots = [...u.slots]
  const id = nonce()
  const count = Math.max(slots.length, 1)
  const pieces = [`#ifdef __clang__
#pragma clang optimize off
#elif defined(__GNUC__)
#pragma GCC optimize ("O0")
#endif
static void *mb_entries[${count}];
static unsigned mb_layouts[${layoutLimit}];
`]
  let pos = 0, index = 0
  for (const fn of u.functions) {
    if (!u.slots.has(fn.symbol)) continue
    const target = `mb_entries[${index++}]`
    pieces.push(source.slice(pos, fn.start), `\n  if (${target}) { ${forward(fn, target)}${fn.result === 'void' ? ' return;' : ''} }`)
    pos = fn.start
  }
  pieces.push(source.slice(pos).replace('moonbit_layout_table = moonbit_layout_table_data;',
    'for (unsigned i = 0; i < sizeof moonbit_layout_table_data / sizeof *moonbit_layout_table_data; ++i) mb_layouts[i] = moonbit_layout_table_data[i];\n  moonbit_layout_table = mb_layouts;'))
  pieces.push(`
// The sole publisher runs on the UI thread, between event dispatch and repaint.
int moonbow_bind_render(void *entry) {
  static void *api[] = {${symbols.map(key => `(void *)&${key}`).join(',\n')}};
  typedef void **(*Bind)(const char *, void **, unsigned *);
  void **next = ((Bind)entry)("${id}", api, mb_layouts);
  if (!next) return 0;
  for (unsigned i = 0; i < ${count}; ++i) mb_entries[i] = next[i];
  return 1;
}
`)
  return { code: pieces.join(''), base: { id, slots, imports: [...imports], ffi: [...u.ffi], symbols: symbols.slice(0, symbols.length - imports.size), globals: [...u.globals], layouts: u.layouts } }
}

// Reuse the live allocator, globals and unchanged framework functions. Keeping
// their addresses in a private table also works with hidden Android symbols.
function patch(source, name, base, offset) {
  const u = unit(source, name)
  if (offset + u.layouts > layoutLimit) return { reason: '当前进程的对象布局表已满' }
  const globals = new Map(base.globals)
  for (const [symbol, type] of u.globals) {
    if (globals.get(symbol) !== type) return { reason: `新增或改变了全局存储 ${symbol}` }
  }
  const next = []
  for (const [symbol, type] of base.slots) {
    if (u.slots.has(symbol) && u.slots.get(symbol) !== type) return { reason: `函数调用约定改变 ${symbol}` }
    next.push(u.slots.has(symbol) ? `(void *)&${symbol}` : '0')
  }
  if (!base.slots.some(([key]) => /2ui(?:6Render|10RenderOnce)6render/.test(key) && u.slots.has(key))) {
    return { reason: '应用没有可复用的 Render 入口' }
  }
  const imports = new Map(base.imports)
  const api = ['static void **mb_api;', '#undef moonbit_free', '#define moonbit_free(obj) moonbit_free_raw(Moonbit_object_header(obj))']
  for (const [i, key] of base.symbols.entries()) {
    if (globals.has(key) && !u.globals.has(key)) continue
    if (base.ffi.includes(key) && !u.ffi.has(key)) continue
    // __typeof__ sees the original declaration, including macro aliases for
    // the C backend's inline retain/release paths.
    api.push(`typedef __typeof__(&${key}) mb_type_${i};\n#undef ${key}\n#define ${key} (*(mb_type_${i})mb_api[${i}])`)
  }
  const parts = [u.data, api.join('\n'), '\n']
  let pos = u.data.length
  for (const fn of u.functions) {
    const item = !fn.local && imports.get(fn.symbol)
    if (!item || item[1] !== fn.type) continue
    parts.push(source.slice(pos, fn.start), `\n  ${forward(fn, `mb_api[${item[0]}]`)}`)
    pos = fn.end
  }
  // Recreate only compiler-lifted constants (for example StringView records).
  // Running moonbit_init here would recreate entities, timers and FFI resources.
  const lifted = []
  for (const [statement] of u.init.slice(0, u.init.indexOf('\nint main(')).matchAll(/^  \S[^;]*;/gm)) {
    if (!/N\d+\w+S\d+/.test(statement)) continue
    if (/\b_M0L|^  _M0\w+\s*=/.test(statement) && !/^  _M0\w+N\d+\w+S\d+\s*=/.test(statement)) continue
    if (/^  (?:_M0\w+N\d+\w+S\d+\s*=|Moonbit_object_header\(_M0\w+N\d+\w+S\d+\)|\(\(struct [^;]*?\)\s*_M0\w+N\d+\w+S\d+\)->)/.test(statement)) lifted.push(statement)
  }
  parts.push(source.slice(pos, source.length - u.init.length), `
#ifdef _WIN32
__declspec(dllexport)
#else
__attribute__((visibility("default")))
#endif
void **moonbow_render(const char *id, void **api, unsigned *layouts) {
  if (memcmp(id, "${base.id}", 33)) return 0;
  static void *entries[] = {${next.join(',\n')}};
  mb_api = api;
  for (unsigned i = 0; i < ${u.layouts}; ++i) layouts[${offset} + i] = moonbit_layout_table_data[i];
${lifted.join('\n')}
  return entries;
}
`)
  // Old callbacks and objects can outlive a repaint. Never reuse their layout
  // indices or unload a module containing their destructors or literal data.
  const code = parts.join('').replace(/(MOONBIT_REGULAR_LAYOUT_CLASS_INDEXED,\s*)(\d+)(?=,)/g,
    (_, prefix, n) => prefix + (offset + Number(n)))
  return { code, end: offset + u.layouts }
}

function targetCompiler(env) {
  if (env.GPUI_MOBILE_CC) {
    const extra = env.GPUI_OHOS_TRIPLE ? ['--target=' + env.GPUI_OHOS_TRIPLE, '--sysroot=' + env.GPUI_OHOS_SYSROOT] : []
    return [env.GPUI_MOBILE_CC, ...extra, '-shared', '-Wl,-z,defs', '-Wl,-z,max-page-size=16384', '-lm']
  }
  if (env.GPUI_IOS_TARGET) return [env.GPUI_IOS_CLANG || env.GPUI_CLANG, '-target', env.GPUI_IOS_TARGET,
    '-isysroot', env.GPUI_IOS_SDKROOT || env.SDKROOT, '-dynamiclib']
  if (process.platform === 'win32') return ['clang', '-shared']
  if (process.platform === 'darwin') return ['cc', '-dynamiclib']
  return ['cc', '-shared', '-Wl,-z,defs', '-lm']
}

function record(dir, name, argv) {
  const args = []
  for (let i = 0; i < argv.length; i++) {
    if (argv[i] === '-rsp-file') args.push(...read(argv[++i]).split(/\r?\n/).filter(s => s && !s.startsWith('#')))
    else args.push(argv[i])
  }
  const [app, ...members] = name.split(',')
  const build = args[0] === 'build-package' && args.includes('-pkg') && [app, ...members].some(module => {
    const pkg = get(args, '-pkg')
    return pkg === module || pkg.startsWith(module + '/')
  })
  const link = args[0] === 'link-core' && args.includes('-main') && get(args, '-main').startsWith(app + '/') && get(args, '-target') === 'native'
  const debug = (build || link) && !args.includes('-O0')
  if (debug) args.push('-O0')
  const result = spawnSync('moonc', debug ? [...argv, '-O0'] : argv, { stdio: 'inherit' })
  if (result.error) throw result.error
  if (result.status !== 0) process.exit(result.status || 1)
  const cwd = process.cwd()
  if (build) writeJSON(path.join(dir, hash(get(args, '-pkg')) + '.json'), { cwd, args })
  if (!link) return
  const file = get(args, '-o')
  const { code, base } = host(read(file), name)
  fs.writeFileSync(file, code)
  writeJSON(path.join(dir, 'host.json'), { cwd, args, base, cc: targetCompiler(process.env) })
}

function setup(dir, name, env) {
  fs.mkdirSync(dir, { recursive: true })
  env.MOONBIT_NEW_NATIVE = '0'
  if (process.platform === 'win32') {
    env.MOONC_OVERRIDE = env.MOONBOW_CLI
    env.MOONBOW_COMPILER = __filename
    env.MOONBOW_RECORD = dir
    env.MOONBOW_MODULE = name
  } else {
    const file = path.join(dir, 'watch-moonc')
    const quote = word => "'" + word.replaceAll("'", "'\\''") + "'"
    fs.writeFileSync(file, `#!/bin/sh
case "$1" in
  link-core|-rsp-file) ;;
  build-package) case " $* " in ${name.split(',').map(m => `*${quote(' -pkg ' + m + '/')}*|*${quote(' -pkg ' + m + ' ')}*`).join('|')}) ;; *) exec moonc "$@" ;; esac ;;
  *) exec moonc "$@" ;;
esac
exec ${[process.execPath, __filename, dir, name].map(quote).join(' ')} "$@"
`, { mode: 0o755 })
    env.MOONC_OVERRIDE = file
    // Xcode's Moon build uses env -i. Carry the hook through in a private
    // framework copy, including when the installed package predates watch.
    if (env.GPUI_ROOT && env.GPUI_IOS_WATCH_ROOT) {
      const root = env.GPUI_IOS_WATCH_ROOT
      const script = 'scripts/ios-build-moon.sh'
      fs.cpSync(root, path.join(dir, 'framework'), { recursive: true,
        filter: file => !['_build', 'target', '.git', '.mooncakes', 'cli'].includes(path.basename(file)) })
      env.GPUI_ROOT = env.MOONBOW_ROOT = path.join(dir, 'framework')
      const copy = path.join(env.GPUI_ROOT, script)
      fs.writeFileSync(copy, read(copy).replace('set -- env -i ',
        `set -- env -i MOONBIT_NEW_NATIVE=0 MOONC_OVERRIDE=${quote(file)} `))
    }
  }
}

function capture(dir) {
  const file = path.join(dir, 'host.json')
  if (!fs.existsSync(file)) return
  const plan = load(file)
  return { ...plan, offset: plan.base.layouts }
}

async function compileRender(plan, dir, name, files, execute) {
  const args = [...plan.args]
  const rsp = path.join(dir, 'candidate.rsp')
  async function replay(args, cwd) {
    fs.writeFileSync(rsp, args.join('\n') + '\n')
    await execute('moonc', ['-rsp-file', rsp], cwd)
  }
  // Never overwrite Moon's .core/.mi files with an uncommitted candidate.
  for (const pkg of files) {
    const key = hash(pkg)
    const record = path.join(dir, key + '.json')
    if (!fs.existsSync(record)) return { reason: `缺少 ${pkg} 的编译参数` }
    const step = load(record)
    const old = path.resolve(step.cwd, get(step.args, '-o'))
    const index = args.findIndex(arg => arg.endsWith('.core') && path.resolve(plan.cwd, arg) === old)
    if (index < 0) return { reason: `当前入口未链接 ${pkg}` }
    const output = path.join(dir, key + '.core')
    step.args[step.args.indexOf('-o') + 1] = output
    await replay(step.args, step.cwd)
    args[index] = output
  }
  const file = path.join(dir, 'render.c')
  args[args.indexOf('-o') + 1] = file
  await replay(args, plan.cwd)
  const result = patch(read(file), name, plan.base, plan.offset)
  if (result.reason) return result
  fs.writeFileSync(file, result.code)
  const out = path.join(dir, 'render.so')
  const [cc, ...flags] = plan.cc
  await execute(cc, ['-I' + path.join(home, 'include'), '-fwrapv', '-fno-strict-aliasing', '-ffp-contract=off',
    '-Wno-unused-value', ...(process.platform === 'win32' ? [] : ['-fPIC', '-fvisibility=hidden']), file, ...flags, '-o', out], dir)
  plan.offset = result.end
  return { file: out, key: nonce() }
}

if (require.main === module) record(process.argv[2], process.argv[3], process.argv.slice(4))
module.exports = { setup, capture, compileRender, host, patch }
