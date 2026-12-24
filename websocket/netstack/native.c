// 鸿蒙：直接操作系统套接字的描述符，补上 ArkTS 接口做不到的两件事。
//
// - 打断：TLS 的握手和发送在系统的线程池里同步进行，对方没有反应时一直占着线程，它自己的
//   close 也要等。只有 shutdown 能让它们马上返回。
// - 释放：6.1 和更早的系统在 TLS 没有连上时，close 直接返回失败，不关闭描述符。
//
// 描述符关闭后号码会被别人用掉，所以每次都先核对 inode。其他平台只留空实现供链接。
//
// 另外提供 IP 地址在证书里的写法，不分平台，Windows 除外。

#include <moonbit.h>

#if defined(_WIN32)

MOONBIT_FFI_EXPORT moonbit_bytes_t moonbow_ws_netstack_ip_name(moonbit_bytes_t host) {
  (void)host;
  return moonbit_make_bytes(0, 0);
}

#else

#include <arpa/inet.h>
#include <string.h>

// `host`（以 NUL 结尾）是 IP 地址时，返回它作为证书备用名称（GeneralName 的 iPAddress）的 DER
// 编码，否则返回空。
MOONBIT_FFI_EXPORT moonbit_bytes_t moonbow_ws_netstack_ip_name(moonbit_bytes_t host) {
  uint8_t address[16];
  int32_t len = 0;
  if (inet_pton(AF_INET, (const char *)host, address) == 1) len = 4;
  else if (inet_pton(AF_INET6, (const char *)host, address) == 1) len = 16;
  if (len == 0) return moonbit_make_bytes(0, 0);
  moonbit_bytes_t name = moonbit_make_bytes(len + 2, 0);
  name[0] = 0x87;
  name[1] = (uint8_t)len;
  memcpy(name + 2, address, (size_t)len);
  return name;
}

#endif

#if defined(__OHOS__)

#include <sys/socket.h>
#include <sys/stat.h>
#include <unistd.h>

// 描述符指着的套接字的 inode，已经关闭时是 -1。
MOONBIT_FFI_EXPORT int64_t moonbow_ws_netstack_inode(int32_t fd) {
  struct stat info;
  return fstat(fd, &info) == 0 && S_ISSOCK(info.st_mode) ? (int64_t)info.st_ino : -1;
}

MOONBIT_FFI_EXPORT void moonbow_ws_netstack_shutdown(int32_t fd, int64_t inode) {
  if (inode >= 0 && moonbow_ws_netstack_inode(fd) == inode) shutdown(fd, SHUT_RDWR);
}

MOONBIT_FFI_EXPORT void moonbow_ws_netstack_close(int32_t fd, int64_t inode) {
  if (inode >= 0 && moonbow_ws_netstack_inode(fd) == inode) close(fd);
}

#else

MOONBIT_FFI_EXPORT int64_t moonbow_ws_netstack_inode(int32_t fd) {
  (void)fd;
  return -1;
}

MOONBIT_FFI_EXPORT void moonbow_ws_netstack_shutdown(int32_t fd, int64_t inode) {
  (void)fd;
  (void)inode;
}

MOONBIT_FFI_EXPORT void moonbow_ws_netstack_close(int32_t fd, int64_t inode) {
  (void)fd;
  (void)inode;
}

#endif
