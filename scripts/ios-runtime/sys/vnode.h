#pragma once
// iOS 公开了 getattrlist 的 ATTR_CMN_OBJTYPE，但没有发布 sys/vnode.h。
// MoonBit 运行时和 moonbitlang/async 的 dir.c、fs.c 按 Darwin enum vtype 解读此字段。
enum vtype { VNON, VREG, VDIR, VBLK, VCHR, VLNK, VSOCK, VFIFO };
