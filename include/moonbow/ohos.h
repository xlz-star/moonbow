// 鸿蒙：其他包的 C 代码取得宿主交给 libmoonbow.so 的对象用，只能在 UI 线程调用。
#ifndef MOONBOW_OHOS_H
#define MOONBOW_OHOS_H

#ifdef __OHOS__
#include <napi/native_api.h>
#include <stdbool.h>

// 应用的 resourceManager（ArkTS 对象）和它所在的环境，GPUIController 在启动 MoonBit 之前交来。
// `manager` 在当前的句柄作用域内有效（MoonBit 总是在 ArkTS 的调用里运行，有作用域）。宿主的
// ArkTS 文件是旧版本、没有交来时返回 false。
bool moonbow_ohos_resources(napi_env *env, napi_value *manager);
#endif

#endif
