'use strict'

// 只用本地文件、模拟器容器及已选设备的调试工具。应用不监听网络端口。
const fs = require('node:fs')
const path = require('node:path')
const { execFile } = require('node:child_process')
const { setTimeout: delay } = require('node:timers/promises')

function command(program, args, data) {
  return new Promise((resolve, reject) => {
    const child = execFile(program, args, { timeout: 5000 }, (error, stdout) => {
      if (error) reject(error)
      else resolve(stdout.trim())
    })
    if (data !== undefined) {
      child.stdin.on('error', error => { if (error.code !== 'EPIPE') reject(error) })
      child.stdin.end(data)
    }
  })
}

function transport(platform, bundle, dir) {
  const name = 'moonbow-watch.json'
  if (platform !== 'desktop' && !/^[\w][\w.-]*$/.test(bundle)) {
    throw Error('需要在 moonbow.json 的 watch 中指定本平台调试应用的包名')
  }
  if (platform === 'android') {
    const sdk = process.env.ANDROID_HOME || process.env.ANDROID_SDK_ROOT
    const adb = sdk ? path.join(sdk, 'platform-tools/adb') : 'adb'
    const file = 'cache/' + name
    const shell = (cmd, input) => command(adb, ['shell', '-T', `run-as ${bundle} sh -c '${cmd}'`], input)
    return {
      path: `/data/data/${bundle}/${file}`,
      write: data => shell(`mkdir -p cache && cat > ${file}.tmp && mv ${file}.tmp ${file}`, data),
      module: (key, bytes) => shell(`mkdir -p cache && cat > ${file}.${key}.so && chmod 500 ${file}.${key}.so`, bytes),
      ack: () => shell(`if [ -f ${file}.ack ]; then cat ${file}.ack; fi`),
      clear: () => shell(`rm -f ${file} ${file}.ack`),
    }
  }
  if (platform === 'ohos') {
    const sdk = process.env.DEVECO_SDK_HOME || process.env.HOS_SDK_HOME
    const hdc = sdk ? path.join(sdk, 'default/openharmony/toolchains/hdc') : 'hdc'
    const target = process.env.HDC_TARGET ? ['-t', process.env.HDC_TARGET] : []
    const file = 'cache/' + name
    const local = path.join(dir, name)
    const shell = cmd => command(hdc, [...target, 'shell', '-b', bundle, cmd])
    return {
      path: '/data/storage/el2/base/' + file,
      async write(data) {
        fs.writeFileSync(local, data)
        await command(hdc, [...target, 'file', 'send', '-b', bundle, local, file + '.tmp'])
        await shell(`mv ${file}.tmp ${file}`)
      },
      async module(key, bytes) {
        const lib = local + '.' + key + '.so'
        fs.writeFileSync(lib, bytes)
        try { await command(hdc, [...target, 'file', 'send', '-b', bundle, lib, file + '.' + key + '.so']) }
        finally { fs.unlinkSync(lib) }
      },
      ack: () => shell(`cat ${file}.ack`),
      clear: () => shell(`rm -f ${file} ${file}.ack`),
    }
  }
  const ios = platform === 'ios'
  const file = ios ? 'tmp/' + name : path.join(dir, name)
  let local = file
  return {
    path: file,
    module(key, bytes) {
      fs.writeFileSync(local + '.' + key + '.so', bytes, { flag: 'wx', mode: 0o500 })
    },
    async write(data) {
      // 每次重装后 CoreSimulator 可能分配新的容器。
      if (ios) {
        const home = await command('xcrun', ['simctl', 'get_app_container',
          process.env.SIMULATOR_UDID || 'booted', bundle, 'data'])
        local = path.join(home, file)
      }
      fs.writeFileSync(local + '.tmp', data, { mode: 0o600 })
      fs.renameSync(local + '.tmp', local)
    },
    ack() {
      return fs.existsSync(local + '.ack') ? fs.readFileSync(local + '.ack', 'utf8').trim() : ''
    },
    clear() {
      fs.rmSync(local, { force: true })
      fs.rmSync(local + '.ack', { force: true })
    },
  }
}

function channel(device, session) {
  let version = 0
  return async function send(message, timeout = 3000) {
    const id = ++version
    const payload = JSON.stringify({ session, version: id, ...message })
    await device.write(payload)
    const end = Date.now() + timeout
    while (Date.now() < end) {
      await delay(65)
      const ack = await device.ack()
      const receipt = `${session}:${id}`
      if (ack.startsWith(receipt + ':')) throw Object.assign(Error(ack.slice(receipt.length + 1)), { displayed: true })
      if (ack === receipt) {
        // 新进程不能重放上一进程收到的保存或重置指令。
        if (message.save || message.reset) await device.clear()
        return
      }
    }
    throw Error('没有收到应用确认，请检查应用是否在前台、调试包名和设备。按 R 可重新部署')
  }
}

module.exports = { transport, channel }
