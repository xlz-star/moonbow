'use strict'

const fs = require('node:fs')
const path = require('node:path')
const { createHash, randomBytes } = require('node:crypto')
const { spawn } = require('node:child_process')
const { createInterface } = require('node:readline')
const { stripVTControlCharacters } = require('node:util')
const { once } = require('node:events')
const { transform, compile, declarations } = require('./compiler.cjs')
const render = require('./render.cjs')
const { runtime } = require('./runtime.cjs')
const { transport, channel } = require('./transport.cjs')

const ignored = new Set(['_build', 'build', 'target', 'dist', 'node_modules', 'oh_modules',
  'DerivedData', 'xcuserdata', 'pkg.generated.mbti', 'oh-package-lock.json5', 'local.properties', 'moonbow.plugins.lock'])
const source = name => !name.startsWith('.') && !ignored.has(name) &&
  !/(_test|_wbtest)\.mbt$|(~|\.sw[op]|\.tmp|\.log|\.xcuserstate)$/.test(name)
const read = file => fs.readFileSync(file, 'utf8')
const digest = bytes => createHash('sha256').update(bytes).digest('hex')
const project = process.cwd()
const log = message => console.log(`[mb] ${message}`)

// 只改动内容变化的文件，保留 Moon、Gradle 与 Xcode 的增量缓存。
function write(file, content) {
  if (fs.existsSync(file) && fs.readFileSync(file).equals(Buffer.from(content))) return
  fs.mkdirSync(path.dirname(file), { recursive: true })
  fs.writeFileSync(file, content)
}

class Sources {
  constructor(schedule) {
    this.schedule = schedule
    this.watches = new Map()
    this.cache = new Map()
  }
  scan(roots, platform, members = []) {
    const files = new Map()
    const seen = new Set()
    const walk = (base, dir, external, member) => {
      const folder = path.join(base, dir)
      if (seen.has(folder)) return
      seen.add(folder)
      if (!this.watches.has(folder)) {
        const watcher = fs.watch(folder, (_, name) => {
          if (!name || source(name)) this.schedule()
        })
        watcher.on('error', error => console.error(`[mb] ${folder}: ${error.message}`))
        this.watches.set(folder, watcher)
      }
      for (const entry of fs.readdirSync(folder, { withFileTypes: true })) {
        if (!source(entry.name)) continue
        const rel = dir ? `${dir}/${entry.name}` : entry.name
        if (!external && !dir && ['android', 'ios', 'ohos'].includes(rel) && rel !== platform) continue
        if (rel === 'ios/Config/Paths.xcconfig' || rel === 'ios/Config/Moonbow.xcconfig' ||
            rel === 'android/moonbow.properties' || rel === 'ohos/entry/libs' ||
            rel === 'ohos/entry/src/main/resources/rawfile/moonbow_assets' ||
            rel === 'ohos/entry/src/main/ets/gpui' || /^ohos\/entry\/src\/main\/cpp\/types\/lib(moonbow|gpui)$/.test(rel)) continue
        if (entry.isDirectory()) {
          if (external && /\.(xcframework|framework)$/.test(rel)) continue
          walk(base, rel, external, member)
        } else if (entry.isFile()) {
          if (external && /\.(aar|jar|a|o|so)$/.test(rel)) continue
          const file = path.join(base, rel)
          const stat = fs.statSync(file, { bigint: true })
          const key = external ? file : rel
          const stamp = `${stat.ino}:${stat.size}:${stat.mtimeNs}:${stat.ctimeNs}`
          const old = this.cache.get(key)
          if (old?.stamp === stamp) files.set(key, old)
          else if (member && rel.endsWith('.mbt')) {
            const body = read(file)
            const folder = path.posix.dirname(rel)
            const pkg = folder === '.' ? member : `${member}/${folder}`
            files.set(key, { stamp, hash: digest(body), external, pkg, shape: declarations(body) })
          } else if (external) files.set(key, { stamp, hash: stamp, external })
          else {
            const bytes = fs.readFileSync(file)
            files.set(key, { stamp, hash: digest(bytes), bytes, mode: Number(stat.mode) & 0o777 })
          }
        }
      }
    }
    walk(project, '', false)
    for (const member of members) walk(member.source.path, '', true, member.name)
    for (const root of roots) walk(root, '', true)
    for (const [folder, watcher] of this.watches) {
      if (!seen.has(folder)) {
        watcher.close()
        this.watches.delete(folder)
      }
    }
    this.cache = files
    return files
  }
  close() {
    for (const watcher of this.watches.values()) watcher.close()
  }
}

// 项目有 l10n.yaml 或 moonbow.json 的 l10n 对象时，开发会话负责重新生成本地化代码。
function l10nConfigured(root) {
  if (fs.existsSync(path.join(root, 'l10n.yaml'))) return true
  try { return !!JSON.parse(read(path.join(root, 'moonbow.json'))).l10n } catch { return false }
}

// 运行生成器的环境：去掉 Windows 上让 mb 充当编译钩子的变量，否则 mb 会把 gen-l10n 当成编译参数。
function l10nEnv(env) {
  const clean = { ...env }
  for (const key of ['MOONBOW_COMPILER', 'MOONBOW_RECORD', 'MOONBOW_MODULE']) delete clean[key]
  return clean
}

// moonbow.json 声明的应用资源，规则和打包时一样，由框架的 scripts/lib/assets.cjs 给出。
function declaredAssets(root, config, tool) {
  if (config.assets === undefined && config.fonts === undefined) return
  if (!tool || !fs.existsSync(tool)) throw Error('moonbow.json 的 assets 和 fonts 需要更新的 Moonbow 框架，请先运行 mb upgrade')
  const { collect, manifest } = require(tool)
  const bundle = collect(root)
  return { entries: bundle.entries, manifest: manifest(bundle, entry => entry.name) }
}

// 一个资源在本轮数据里的写法：JSON 给解析结果和原文，其他文字给原文，二进制给 base64。
function assetValue(values, name, rel, bytes) {
  const text = bytes.toString()
  if (/\.json$/i.test(name)) {
    try { values['asset:' + name] = JSON.parse(text) }
    catch (error) { throw Error(`${rel}: ${error.message}`) }
    values['raw:' + name] = text
  } else if (!/\.(png|jpe?g|webp|gif|bmp|ico|ttf|otf)$/i.test(name) && Buffer.from(text).equals(bytes)) {
    values['raw:' + name] = text
  } else values['asset:' + name] = bytes.toString('base64')
}

function prepare(files, entry, name, baseline, assets) {
  const staged = new Map(), values = Object.create(null), components = [], imports = new Set()
  let attached = false
  const native = createHash('sha256')
  const shape = createHash('sha256')
  const inputs = createHash('sha256')
  const declared = new Set(assets?.entries.map(entry => entry.rel))
  for (const [rel, file] of files) {
    if (file.pkg) {
      native.update(rel).update(file.hash)
      shape.update(rel).update(file.shape)
      continue
    }
    if (file.external || rel.startsWith('scripts/')) inputs.update(rel).update(file.hash)
    if (file.external) continue
    if (rel.startsWith('assets/')) {
      assetValue(values, rel.slice(7).normalize('NFC'), rel, file.bytes)
      continue
    }
    if (declared.has(rel)) continue
    if (rel === 'moonbow.json' && assets) {
      // 资源随本轮数据交给应用，开发副本里没有这些文件，也就不声明。
      const { assets: _, fonts, ...config } = JSON.parse(file.bytes.toString())
      const body = JSON.stringify(config)
      shape.update(rel).update(body)
      staged.set(rel, body)
      continue
    }
    if (rel === 'moon.work') {
      shape.update(file.hash)
      native.update(file.hash)
      continue
    }
    if (rel.startsWith('mbwatch/')) throw Error('开发副本需要保留 mbwatch 包名')
    const extra = rel.endsWith('.watch.mbt.in')
    if (!extra && !rel.endsWith('.mbt')) {
      // ARB 和 l10n.yaml 只是 mb gen-l10n 的输入，影响构建的是生成的 .mbt；改文案时界面仍可热重载。
      if (!rel.endsWith('.arb') && rel !== 'l10n.yaml') shape.update(rel).update(file.hash)
      staged.set(rel, file.bytes)
      continue
    }
    const dst = extra ? rel.slice(0, -3) : rel
    const folder = path.posix.dirname(dst)
    const text = file.bytes.toString()
    const plain = extra || (baseline && !baseline.imports.has(folder) && !text.includes('@mbwatch.'))
    const result = plain ? { source: text, values: {}, components: [] } :
      (file.compiled ??= transform(rel, text, baseline?.keys))
    Object.assign(values, result.values)
    components.push(...result.components)
    for (const component of result.components) {
      if (component.params.length) values[':source:' + component.key] = `${rel} · ${component.name}`
    }
    let body = result.source.replace(/^([ \t]*)\/\/[ \t]*@moonbow:dev[ \t]+/gm, '$1')
    if (folder === entry) {
      body = body.replace(/^([ \t]*(?:let\s+\w+\s*=\s*|@\w+\.run\(\s*)?)@ui\.App::new\(\)/gm, (_, before) => {
        attached = true
        return `${before}@mbwatch.attach(@ui.App::new())`
      })
    }
    if (body.includes('@mbwatch.')) imports.add(folder)
    shape.update(dst).update('\0').update(extra ? body : (file.shape ??= declarations(body))).update('\0')
    staged.set(dst, body)
  }
  if (!attached) throw Error(`没有在 ${entry} 中找到 @ui.App::new()，请在入口创建应用`)
  if (components.length || baseline?.keys.size) {
    const manifest = staged.get('moon.mod').toString()
    if (!/"justjavac\/quickjs@/.test(manifest)) {
      staged.set('moon.mod', manifest.replace(/^import\s*\{/m, '$&\n  "justjavac/quickjs@0.2.4",'))
    }
  }
  if (baseline) for (const folder of baseline.imports) {
    if (staged.has(path.posix.join(folder, 'moon.pkg'))) imports.add(folder)
  }
  for (const folder of imports) {
    const pkg = path.posix.join(folder, 'moon.pkg')
    if (!staged.has(pkg)) throw Error(`缺少 ${pkg}`)
    staged.set(pkg, `import { "${name}/mbwatch" }\n\n` + staged.get(pkg))
  }
  if (assets) {
    const fonts = new Set(assets.manifest.fonts.flatMap(font => font.files))
    const content = createHash('sha256')
    // 字体在启动时注册，换了字体要重启才生效，所以算进构建形状；其他资源更新数据即可。
    const restart = text => { native.update(text); shape.update(text) }
    restart(JSON.stringify(assets.manifest.fonts))
    for (const { name, rel, file } of assets.entries) {
      const bytes = files.get(rel)?.bytes ?? fs.readFileSync(file)
      const hash = files.get(rel)?.hash ?? digest(bytes)
      if (fonts.has(name)) restart(`${name}\0${hash}`)
      if (values['asset:' + name] === undefined && values['raw:' + name] === undefined) assetValue(values, name, rel, bytes)
      content.update(name).update('\0').update(hash)
    }
    values[':assets'] = { ...assets.manifest, content: content.digest('hex') }
  }
  for (const [rel, data] of staged) native.update(rel).update('\0').update(data).update('\0')
  return { staged, values, components, imports, keys: new Set(components.map(c => c.key)),
    shape: shape.digest('hex'), native: native.digest('hex'), inputs: inputs.digest('hex') }
}

function syncStage(stage, files, data) {
  const index = path.join(stage, '.watch-files.json')
  const previous = fs.existsSync(index) ? JSON.parse(read(index)) : []
  for (const name of previous) {
    if (data.has(name)) continue
    const file = path.resolve(stage, name)
    if (file.startsWith(stage + path.sep)) fs.rmSync(file, { force: true })
  }
  for (const [rel, content] of data) {
    const dst = path.join(stage, rel)
    write(dst, content)
    if (files.get(rel)?.mode & 0o111) fs.chmodSync(dst, files.get(rel).mode)
  }
  write(index, JSON.stringify([...data.keys()]))
}

// 一次只跑一轮，构建期间的多次保存合为下一轮。显式重启优先于普通保存。
function queue(update) {
  let timer, pending = 0, busy = false, closed = false
  async function drain() {
    if (busy || closed || !pending) return
    busy = true
    const mode = pending
    pending = 0
    try { await update(mode) } catch (error) {
      if (!closed) console.error(`[mb] ${error.message}\n[mb] 更新未完成。等待下次保存或按 r 重试`)
    } finally {
      busy = false
      if (pending && !closed) schedule(pending)
    }
  }
  function schedule(mode = 1) {
    if (closed) return
    pending = Math.max(mode, pending)
    clearTimeout(timer)
    timer = setTimeout(drain, pending === 1 ? 160 : 0)
  }
  return { schedule, close() { closed = true; clearTimeout(timer) } }
}

function compilerDiagnostic(item, stage) {
  const file = item.path?.replace(stage + path.sep, '').replace(project + path.sep, '')
  const location = [file, item.loc?.split('-')[0]].filter(Boolean).join(':')
  return { title: `编译错误  E${item.error_code}`, location, message: item.message,
    context: item.context?.trimEnd() || '' }
}

function diagnostic(error, stage) {
  if (error.diagnostic) return error.diagnostic
  const detail = stripVTControlCharacters(error.detail || error.message)
    .replaceAll(stage + path.sep, '').replaceAll(project + path.sep, '').trim()
  const lines = detail.split('\n')
  const start = lines.findIndex(line => /\berror:|undefined symbols|^error\b/i.test(line))
  const message = (start < 0 ? lines.slice(-16) : lines.slice(start, start + 16)).join('\n')
  return { title: '热重载失败', location: error.detail ? error.message : '', message: message.slice(0, 4096), context: '' }
}

async function run(platform, entry, script) {
  const desktop = platform === 'desktop'
  const config = fs.existsSync('moonbow.json') ? JSON.parse(read('moonbow.json')) : {}
  const custom = !!config.mobile_script
  const env = { ...process.env, MOONBOW_WATCH: '1', MOONBOW_PROJECT_ROOT: project }
  const pluginTool = env.MOONBOW_ROOT && path.join(env.MOONBOW_ROOT, 'scripts/lib/plugins.cjs')
  // render.setup 会把 iOS 的 MOONBOW_ROOT 换成私有副本，这里先记下框架原来的位置。
  const assetTool = env.MOONBOW_ROOT && path.join(env.MOONBOW_ROOT, 'scripts/lib/assets.cjs')
  env.MOONBOW_PLUGINS_LOCK = path.join(project, 'moonbow.plugins.lock')
  let workspace = [], members = [], recording, desktopEnv = {}
  const roots = []
  for (const [variable, fallback] of Object.entries(config.watch?.inputs ?? {})) {
    if (!/^[A-Z_][A-Z_0-9]*_ROOT$/.test(variable)) throw Error(`无效的外部源码路径变量 ${variable}`)
    const root = path.resolve(env[variable] || fallback)
    env[variable] = root
    roots.push(root)
  }
  const dir = path.join(project, '_build', 'moonbow-watch', platform)
  const stage = path.join(dir, 'project')
  const modules = path.join(dir, 'modules')
  // Xcode 的 MoonBit 构建阶段用 env -i，热重载的编译钩子要放进私有的框架副本（见 render.cjs）。
  if (platform === 'ios') env.GPUI_IOS_WATCH_ROOT = env.GPUI_ROOT
  fs.mkdirSync(dir, { recursive: true })
  const lock = path.join(dir, 'owner')
  if (fs.existsSync(lock)) {
    try { process.kill(Number(read(lock)), 0); throw Error(`已有 ${platform} 开发会话在运行`) }
    catch (error) { if (error.code !== 'ESRCH') throw error }
    fs.unlinkSync(lock)
  }
  const device = transport(platform, config.watch?.[platform] ?? env.BUNDLE_ID, dir)
  const session = randomBytes(16).toString('hex')
  const send = channel(device, session)
  env.GPUI_APP_ROOT = env.MOONBOW_APP_ROOT = stage
  if (env.OHOS_SIGNING_CONFIG) env.OHOS_SIGNING_CONFIG = path.resolve(env.OHOS_SIGNING_CONFIG)
  let current, building, application, quitting = false, lastComponents, compiled
  let failed = false
  const changes = queue(async mode => {
    try {
      await update(mode)
      failed = false
    } catch (error) {
      failed = true
      // Load errors are already displayed by the target before its negative ack.
      if (current && !quitting && !error.displayed) {
        try { await send({ diagnostic: diagnostic(error, stage) }) }
        catch (cause) { log(`无法向应用发送错误信息，${cause.message}`) }
      }
      throw error
    }
  })
  const sources = new Sources(changes.schedule)
  fs.writeFileSync(lock, String(process.pid), { flag: 'wx' })
  process.on('exit', () => fs.rmSync(lock, { force: true }))

  async function execute(command, args, cwd, capture = false, childEnv = env) {
    if (quitting) throw Error('会话已结束')
    building = spawn(command, args, {
      cwd, env: childEnv, detached: process.platform !== 'win32',
      stdio: ['ignore', 'pipe', 'pipe'],
    })
    let output = '', detail = '', problem
    const compiler = command === 'moonc' || (command === 'moon' && args[0] === 'check')
    for (const stream of [building.stdout, building.stderr]) {
      const target = stream === building.stdout ? process.stdout : process.stderr
      if (capture && target === process.stdout) {
        stream.setEncoding('utf8').on('data', chunk => { output += chunk })
        continue
      }
      createInterface({ input: stream, crlfDelay: Infinity }).on('line', line => {
        if (compiler && line.startsWith('{"$message_type":"diagnostic"')) {
          const item = JSON.parse(line)
          const info = compilerDiagnostic(item, stage)
          target.write(`${info.location} ${item.level} [${item.error_code}] ${info.message}\n${info.context}\n`)
          if (item.level !== 'error') return
          if (!problem) problem = info
          else if (problem.context.length < 32768) {
            problem.context += `\n\n${info.location}  E${item.error_code}\n${info.message}\n${info.context}`
          }
          return
        }
        target.write(line + '\n')
        detail = (detail + line + '\n').slice(-65536)
      })
    }
    const [status] = await once(building, 'close')
    building = undefined
    if (status !== 0) {
      if (capture) console.error(output)
      throw Object.assign(Error(`${command} ${args[0]} 失败`), { detail: detail.trim(), diagnostic: problem })
    }
    return output
  }

  // 有 l10n 配置时，每轮先按 ARB 重新生成本地化代码；生成的 .mbt 内容变了，才会走下面正常的增量构建。
  async function generateL10n() {
    if (!env.MOONBOW_CLI || !l10nConfigured(project)) return
    const output = await execute(env.MOONBOW_CLI, ['gen-l10n'], project, true, l10nEnv(env))
    if (!output.includes('已是最新')) process.stdout.write(output)
  }

  async function update(mode) {
    const start = Date.now()
    await generateL10n()
    let files = sources.scan(roots, platform, members.filter(m => fs.existsSync(m.source.path)))
    if (!current || failed || ['moon.work', 'moon.mod'].some(key => files.get(key)?.hash !== current.files.get(key)?.hash)) {
      const tree = JSON.parse(await execute('moon', ['tree', '--json'], project, true))
      workspace = tree.modules.filter(m => m.source.kind === 'local' && fs.realpathSync(m.source.path) !== project)
      members = workspace.filter(m => m.name !== 'xlz-star/moonbow')
      files = sources.scan(roots, platform, members)
    }
    if (mode === 1 && current && !failed && files.size === current.files.size &&
        [...files].every(([rel, file]) => current.files.get(rel)?.hash === file.hash)) return
    const name = files.get('moon.mod')?.bytes.toString().match(/^name\s*=\s*"([^"]+)"/m)?.[1]
    if (!name) throw Error('请检查 moon.mod 中的应用名称')
    const names = [name, ...members.map(m => m.name)].join(',')
    if (recording !== names) {
      render.setup(modules, names, env)
      recording = names
    }
    if (!current || [...files].some(([rel, file]) => /\.mbt$|moon\.(pkg|mod|work)$/.test(rel) &&
        current.files.get(rel)?.hash !== file.hash) || [...current.files.keys()].some(rel => !files.has(rel))) {
      await execute('moon', ['check', '--target', 'native', '--no-mbti', '--output-json', '-q', entry], project)
    }
    const settings = files.has('moonbow.json') ? JSON.parse(files.get('moonbow.json').bytes) : {}
    const assets = declaredAssets(project, settings, assetTool)
    const next = prepare(files, entry, name, mode === 3 ? undefined : current?.baseline, assets)
    let changed = !current || next.native !== current.native || next.inputs !== current.inputs
    const signature = JSON.stringify(next.components)
    if (signature !== lastComponents) {
      compiled = await compile(next.components, path.join(dir, 'components'))
      lastComponents = signature
    }
    if (current?.plan && mode !== 3 && changed && next.inputs === current.inputs &&
        next.shape === current.shape && (!compiled || current.live)) {
      const packages = new Set()
      for (const [file, body] of next.staged) {
        if (!file.endsWith('.mbt')) continue
        // A previous attempt may have failed before publication. Always sync
        // the complete candidate and compare against the original host build.
        if (body !== current.baseline.staged.get(file)) packages.add(name + '/' + path.posix.dirname(file))
        write(path.join(stage, file), body)
      }
      for (const [file, input] of files) {
        if (input.pkg && input.hash !== current.hostFiles.get(file)?.hash) packages.add(input.pkg)
      }
      const candidate = await render.compileRender(current.plan, modules, names, packages, execute)
      if (candidate.reason) log(`需要重新构建，${candidate.reason}`)
      else {
        await device.module(candidate.key, fs.readFileSync(candidate.file))
        next.values[':render'] = candidate.key
        changed = false
      }
    }
    if (current && !changed && mode !== 3) {
      if (compiled && (current.program !== compiled || mode === 2 || failed)) next.values[':program'] = compiled
      await send({ values: next.values })
      current.program = compiled
      current.files = files
      current.native = next.native
      log(`${next.values[':render'] ? 'Render ' : ''}热重载完成，保留进程和状态 · ${Date.now() - start} ms`)
      return
    }

    const reuse = !!current && current.inputs === next.inputs
    env.MOONBOW_REUSE_INPUTS = reuse ? '1' : '0'
    log(`${current ? '增量构建' : '首次构建'} ${platform}${roots.length && reuse ? '，复用外部原生库' : ''}`)
    if (files.has('moon.work') || workspace.length) {
      const members = workspace.map(m => m.source.path)
      next.staged.set('moon.work', `members = ${JSON.stringify(['.', ...members])}\n`)
    }
    if (compiled) next.values[':program'] = compiled
    for (const [file, contents] of Object.entries(runtime({ path: device.path, session, values: next.values, platform, assets: !!assets }))) {
      next.staged.set('mbwatch/' + file, contents)
    }
    syncStage(stage, files, next.staged)
    await execute('moon', ['check', '--target', 'native', '--no-mbti', '--output-json', '-q', entry], stage)
    let binary
    if (desktop) {
      if (pluginTool && fs.existsSync(pluginTool)) {
        for (const key of Object.keys(desktopEnv)) {
          if (process.env[key] === undefined) delete env[key]
          else env[key] = process.env[key]
        }
        const os = { darwin: 'macos', win32: 'windows', linux: 'linux' }[process.platform]
        desktopEnv = JSON.parse(await execute(process.execPath, [pluginTool, 'desktop', os, entry], stage, true))
        Object.assign(env, desktopEnv)
      }
      const output = await execute('moon', ['run', '--target', 'native', '--debug', '--build-only', '-q', entry], stage, true)
      binary = JSON.parse(output).artifacts_path?.[0]
      if (!binary) throw Error('moon run 没有报告可执行文件路径')
    }
    if (current) {
      if (mode === 3) {
        try { await send({ reset: true }) } catch (error) { log(`无法联系旧进程，强制重启。${error.message}`) }
      } else await send({ save: true })
    }
    if (desktop) {
      application?.kill()
      application = spawn(binary, [], { cwd: project, env, stdio: ['ignore', 'inherit', 'inherit'] })
      application.on('error', error => console.error(error.message))
    } else {
      // mb 传入 MOONBOW_BUILD_MODE=debug：鸿蒙的 hdc -b 只接受 debug HAP。
      // 框架自带的流程从 GPUI_ROOT 取脚本：iOS 热重载时它是带编译钩子的私有副本，脚本按自己所在的
      // 目录定位框架，生成的 Moonbow.xcconfig 和 Xcode 的 MoonBit 构建阶段才会用到这个副本。
      const args = custom ? [script, platform, 'run', entry]
        : [path.join(env.GPUI_ROOT, 'scripts', 'app', `${platform}.sh`), 'run', entry]
      await execute('sh', args, stage)
    }
    if (quitting) return
    delete next.values[':program'] // 程序已编入本轮启动数据。
    await send({ values: next.values }, 12000)
    current = { name, native: next.native, inputs: next.inputs, files, hostFiles: files, program: compiled,
      shape: next.shape, baseline: next, plan: render.capture(modules), live: !!compiled }
    log(`${platform} 应用已确认启动 · ${Date.now() - start} ms`)
  }

  function quit() {
    if (quitting) return
    quitting = true
    changes.close()
    sources.close()
    if (process.stdin.isTTY) process.stdin.setRawMode(false)
    process.stdin.pause()
    process.stdin.unref?.()
    process.stdin.destroy()
    if (building?.pid) {
      if (process.platform === 'win32') building.kill()
      else {
        try { process.kill(-building.pid, 'SIGTERM') }
        catch (error) { if (error.code !== 'ESRCH') throw error }
      }
    }
    application?.kill()
    log('开发会话已结束')
  }
  process.once('SIGINT', quit)
  process.once('SIGTERM', quit)
  if (process.stdin.isTTY) process.stdin.setRawMode(true)
  process.stdin.on('data', data => {
    for (const key of data.toString()) {
      if (key === 'q' || key === '\x03' || key === '\x04') return quit()
      if (key === 'r') changes.schedule(2)
      if (key === 'R') changes.schedule(3)
      if (key === 'c') console.clear()
    }
  })
  log(`正在监听 ${platform} · r 重载 · R 重启并清除开发快照 · c 清屏 · q 退出`)
  changes.schedule(2)
}

if (require.main === module) run(...process.argv.slice(2)).catch(error => {
  console.error(`[mb] ${error.message}`)
  process.exitCode = 1
})
module.exports = { prepare, declaredAssets, queue, syncStage, Sources, l10nConfigured, l10nEnv }
