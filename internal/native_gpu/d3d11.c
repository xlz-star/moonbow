#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#define COBJMACROS
#include <d3d11_4.h>
#include <dxgi1_2.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include "moonbit.h"
#include "waker.h"

#include "vs_quad.h"
#include "fs_quad.h"
#include "vs_shadow.h"
#include "fs_shadow.h"
#include "vs_sprite.h"
#include "fs_sprite.h"
#include "vs_poly_sprite.h"
#include "fs_poly_sprite.h"
#include "vs_image.h"
#include "fs_image.h"
#include "vs_path_sprite.h"
#include "fs_path_sprite.h"

#include "vs_backdrop.h"
#include "fs_backdrop.h"
#include "vs_gradient_quad.h"
#include "fs_gradient_quad.h"
#include "vs_gradient_sprite.h"
#include "fs_gradient_sprite.h"
#include "vs_path.h"
#include "fs_path.h"

// 与 WGSL 的实例缓冲 t1..t10 一一对应。t0 留给采样纹理。
#define SHADERS(kind) {vs_##kind, sizeof(vs_##kind), fs_##kind, sizeof(fs_##kind)}
static const struct {
  const BYTE *vs;
  SIZE_T vs_size;
  const BYTE *ps;
  SIZE_T ps_size;
} shaders[] = {
    SHADERS(quad), SHADERS(shadow), SHADERS(sprite),
    SHADERS(poly_sprite), SHADERS(image), SHADERS(path_sprite), SHADERS(backdrop),
    SHADERS(gradient_quad), SHADERS(gradient_sprite), SHADERS(path)};

typedef struct {
  ID3D11VertexShader *vs;
  ID3D11PixelShader *ps;
  ID3D11Buffer *instances;
  ID3D11ShaderResourceView *view;
  UINT capacity;
} Pipeline;

typedef struct {
  ID3D11RenderTargetView *target;
  ID3D11ShaderResourceView *view;
  UINT width, height;
} Attachment;

typedef struct {
  HWND window;
  int transparent;
  ID3D11Device *device;
  ID3D11DeviceContext *context;
  IDXGISwapChain1 *swap;
  ID3D11RenderTargetView *target;
  ID3D11Texture2D *offscreen;
  UINT width, height;
  ID3D11Buffer *viewport, *batch;
  UINT first_instance;
  Attachment *attachments;
  int capacity;
  Pipeline pipelines[ARRAYSIZE(shaders)];
  // 设备移除的通知。系统没有这个接口时都是 NULL
  ID3D11Device4 *watched;
  HANDLE removed, removed_wait;
  DWORD removed_cookie;
} Renderer;

#define DROP(p) do { if (p) { (p)->lpVtbl->Release(p); (p) = NULL; } } while (0)

static int failed(HRESULT hr, const char *action) {
  if (SUCCEEDED(hr)) return 0;
  fprintf(stderr, "Moonbow D3D11 %s: 0x%08lx\n", action, (unsigned long)hr);
  return 1;
}

static void CALLBACK device_removed(void *data, BOOLEAN timed_out) {
  (void)data;
  (void)timed_out;
  gpui_native_wake();
}

// 更新显卡驱动或驱动超时重置会移除设备。静止的窗口没有下一次 Present 来发现它，请系统在那一刻
// 唤醒主线程。Windows 10 1703 之前没有这个接口，等下一次绘制时发现。
static void watch_device(Renderer *r) {
  static const GUID device4 = {0x8992ab71, 0x02e6, 0x4b8d, {0xba, 0x48, 0xb0, 0x56, 0xdc, 0xda, 0x42, 0xc4}};
  if (FAILED(ID3D11Device_QueryInterface(r->device, &device4, (void **)&r->watched))) return;
  r->removed = CreateEventW(NULL, FALSE, FALSE, NULL);
  if (!r->removed ||
      FAILED(ID3D11Device4_RegisterDeviceRemovedEvent(r->watched, r->removed, &r->removed_cookie))) {
    DROP(r->watched);
    return;
  }
  if (!RegisterWaitForSingleObject(&r->removed_wait, r->removed, device_removed, NULL, INFINITE,
                                   WT_EXECUTEONLYONCE)) r->removed_wait = NULL;
}

static void unwatch_device(Renderer *r) {
  if (r->watched) ID3D11Device4_UnregisterDeviceRemoved(r->watched, r->removed_cookie);
  if (r->removed_wait) UnregisterWaitEx(r->removed_wait, INVALID_HANDLE_VALUE);
  if (r->removed) CloseHandle(r->removed);
  DROP(r->watched);
}

void gpui_native_release(Renderer *r) {
  unwatch_device(r);
  if (r->context) ID3D11DeviceContext_ClearState(r->context);
  for (UINT i = 0; i < ARRAYSIZE(shaders); ++i) {
    Pipeline *p = &r->pipelines[i];
    DROP(p->view);
    DROP(p->instances);
    DROP(p->vs);
    DROP(p->ps);
  }
  for (int i = 0; i < r->capacity; i++) {
    DROP(r->attachments[i].target);
    DROP(r->attachments[i].view);
  }
  free(r->attachments);
  DROP(r->batch);
  DROP(r->viewport);
  DROP(r->target);
  DROP(r->offscreen);
  DROP(r->swap);
  // 立即销毁旧交换链，允许同一 HWND 随后重新创建翻转交换链。
  if (r->context) ID3D11DeviceContext_Flush(r->context);
  DROP(r->context);
  DROP(r->device);
  free(r);
}

static HRESULT create_swap_chain(Renderer *r, UINT width, UINT height) {
  // 允许提交下一帧，同时限制排队深度。只允许一帧会让 Present 等待上一帧。
  const UINT buffer_count = 2;
  IDXGIDevice1 *dxgi = NULL;
  IDXGIAdapter *adapter = NULL;
  IDXGIFactory2 *factory = NULL;
  HRESULT hr = ID3D11Device_QueryInterface(r->device, &IID_IDXGIDevice1, (void **)&dxgi);
  if (SUCCEEDED(hr)) hr = IDXGIDevice1_SetMaximumFrameLatency(dxgi, buffer_count);
  if (SUCCEEDED(hr)) hr = IDXGIDevice1_GetAdapter(dxgi, &adapter);
  if (SUCCEEDED(hr)) hr = IDXGIAdapter_GetParent(adapter, &IID_IDXGIFactory2, (void **)&factory);
  if (SUCCEEDED(hr)) {
    DXGI_SWAP_CHAIN_DESC1 desc = {0};
    desc.Width = width;
    desc.Height = height;
    desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
    desc.SampleDesc.Count = 1;
    desc.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
    if (r->transparent) {
      // 翻转模型的 HWND 交换链不支持透明度。位块传输模型把带透明度的画面写进窗口的重定向表面，
      // 由 DWM 混合
      desc.BufferCount = 1;
      desc.SwapEffect = DXGI_SWAP_EFFECT_DISCARD;
      desc.AlphaMode = DXGI_ALPHA_MODE_UNSPECIFIED;
    } else {
      desc.BufferCount = buffer_count;
      desc.SwapEffect = DXGI_SWAP_EFFECT_FLIP_DISCARD;
      desc.AlphaMode = DXGI_ALPHA_MODE_IGNORE;
    }
    hr = IDXGIFactory2_CreateSwapChainForHwnd(factory, (IUnknown *)r->device, r->window,
                                              &desc, NULL, NULL, &r->swap);
    if (SUCCEEDED(hr)) IDXGIFactory2_MakeWindowAssociation(factory, r->window, DXGI_MWA_NO_ALT_ENTER);
  }
  DROP(factory);
  DROP(adapter);
  DROP(dxgi);
  return hr;
}

// 同一个立即上下文只在窗口线程使用。固定管线状态由上下文持有，绘制时只换图元和纹理。
static HRESULT setup(Renderer *r) {
  const D3D_FEATURE_LEVEL level = D3D_FEATURE_LEVEL_11_0;
  const UINT flags = D3D11_CREATE_DEVICE_BGRA_SUPPORT | D3D11_CREATE_DEVICE_SINGLETHREADED;
  HRESULT hr = D3D11CreateDevice(NULL, D3D_DRIVER_TYPE_HARDWARE, NULL, flags, &level, 1,
                                D3D11_SDK_VERSION, &r->device, NULL, &r->context);
  if (hr == DXGI_ERROR_UNSUPPORTED) {
    hr = D3D11CreateDevice(NULL, D3D_DRIVER_TYPE_WARP, NULL, flags, &level, 1,
                           D3D11_SDK_VERSION, &r->device, NULL, &r->context);
  }
  if (FAILED(hr)) return hr;
  ID3D11DeviceContext *c = r->context;
  ID3D11DeviceContext_IASetPrimitiveTopology(c, D3D11_PRIMITIVE_TOPOLOGY_TRIANGLESTRIP);
  D3D11_RASTERIZER_DESC raster = {0};
  raster.FillMode = D3D11_FILL_SOLID;
  raster.CullMode = D3D11_CULL_NONE;
  raster.DepthClipEnable = TRUE;
  ID3D11RasterizerState *state = NULL;
  hr = ID3D11Device_CreateRasterizerState(r->device, &raster, &state);
  if (FAILED(hr)) return hr;
  ID3D11DeviceContext_RSSetState(c, state);
  DROP(state);
  D3D11_BLEND_DESC blend = {0};
  D3D11_RENDER_TARGET_BLEND_DESC *color = &blend.RenderTarget[0];
  color->BlendEnable = TRUE;
  color->SrcBlend = D3D11_BLEND_SRC_ALPHA;
  color->SrcBlendAlpha = D3D11_BLEND_ONE;
  color->DestBlend = color->DestBlendAlpha = D3D11_BLEND_INV_SRC_ALPHA;
  color->BlendOp = color->BlendOpAlpha = D3D11_BLEND_OP_ADD;
  color->RenderTargetWriteMask = D3D11_COLOR_WRITE_ENABLE_ALL;
  ID3D11BlendState *blend_state = NULL;
  hr = ID3D11Device_CreateBlendState(r->device, &blend, &blend_state);
  if (FAILED(hr)) return hr;
  ID3D11DeviceContext_OMSetBlendState(c, blend_state, NULL, UINT_MAX);
  DROP(blend_state);
  D3D11_BUFFER_DESC desc = {0};
  desc.ByteWidth = 16;
  desc.BindFlags = D3D11_BIND_CONSTANT_BUFFER;
  hr = ID3D11Device_CreateBuffer(r->device, &desc, NULL, &r->viewport);
  if (FAILED(hr)) return hr;
  const UINT zero[4] = {0};
  const D3D11_SUBRESOURCE_DATA initial = {zero, 0, 0};
  hr = ID3D11Device_CreateBuffer(r->device, &desc, &initial, &r->batch);
  if (FAILED(hr)) return hr;
  ID3D11Buffer *constants[] = {r->viewport, r->batch};
  ID3D11DeviceContext_VSSetConstantBuffers(c, 0, 2, constants);
  return S_OK;
}

// handle 是 HWND 的整数值，为 0 时用一张可读回的纹理走相同的绘制路径。`transparent` 非 0 时
// 画面的透明度交给 DWM 混合，窗口要先用 `DwmEnableBlurBehindWindow` 开启（SDL 的透明窗口已经开启）。
Renderer *gpui_native_new(uint64_t handle, int32_t transparent) {
  Renderer *r = calloc(1, sizeof(*r));
  if (!r) return NULL;
  r->window = (HWND)(uintptr_t)handle;
  r->transparent = transparent;
  if (failed(setup(r), "create device and states")) {
    gpui_native_release(r);
    return NULL;
  }
  if (r->window) watch_device(r);
  return r;
}

// 立即上下文按提交顺序执行，没有需要等待的帧。与 Metal 的原生接口保持一致。
int32_t gpui_native_prepare(Renderer *r) {
  (void)r;
  return 1;
}

int32_t gpui_native_resize(Renderer *r, uint32_t width, uint32_t height) {
  if (r->target && r->width == width && r->height == height) return 1;
  ID3D11DeviceContext_OMSetRenderTargets(r->context, 0, NULL, NULL);
  DROP(r->target);
  DROP(r->offscreen);
  HRESULT hr;
  if (r->window) {
    hr = r->swap ? IDXGISwapChain1_ResizeBuffers(r->swap, 0, width, height, DXGI_FORMAT_UNKNOWN, 0)
                 : create_swap_chain(r, width, height);
    if (failed(hr, "swap chain")) return 0;
    ID3D11Texture2D *back = NULL;
    hr = IDXGISwapChain1_GetBuffer(r->swap, 0, &IID_ID3D11Texture2D, (void **)&back);
    if (failed(hr, "GetBuffer")) return 0;
    hr = ID3D11Device_CreateRenderTargetView(r->device, (ID3D11Resource *)back, NULL, &r->target);
    DROP(back);
  } else {
    // 像素对照测试与窗口共用管线，用 RGBA 纹理直接读回。
    D3D11_TEXTURE2D_DESC desc = {0};
    desc.Width = width;
    desc.Height = height;
    desc.ArraySize = desc.MipLevels = desc.SampleDesc.Count = 1;
    desc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    desc.BindFlags = D3D11_BIND_RENDER_TARGET;
    hr = ID3D11Device_CreateTexture2D(r->device, &desc, NULL, &r->offscreen);
    if (failed(hr, "offscreen texture")) return 0;
    hr = ID3D11Device_CreateRenderTargetView(r->device, (ID3D11Resource *)r->offscreen, NULL, &r->target);
  }
  if (failed(hr, "render target")) return 0;
  r->width = width;
  r->height = height;
  const D3D11_VIEWPORT viewport = {0, 0, (float)width, (float)height, 0, 1};
  ID3D11DeviceContext_RSSetViewports(r->context, 1, &viewport);
  const float size[] = {(float)width, (float)height, 0, 0};
  ID3D11DeviceContext_UpdateSubresource(r->context, (ID3D11Resource *)r->viewport, 0, NULL, size, 0, 0);
  return 1;
}

static HRESULT create_pipeline(Renderer *r, UINT index) {
  Pipeline *p = &r->pipelines[index];
  HRESULT hr;
  if (index == 4 || index == 6) {
    D3D11_SAMPLER_DESC desc = {0};
    desc.Filter = D3D11_FILTER_MIN_MAG_MIP_LINEAR;
    desc.AddressU = desc.AddressV = desc.AddressW = D3D11_TEXTURE_ADDRESS_CLAMP;
    desc.ComparisonFunc = D3D11_COMPARISON_NEVER;
    desc.MaxLOD = D3D11_FLOAT32_MAX;
    ID3D11SamplerState *sampler = NULL;
    hr = ID3D11Device_CreateSamplerState(r->device, &desc, &sampler);
    if (FAILED(hr)) return hr;
    ID3D11DeviceContext_PSSetSamplers(r->context, 0, 1, &sampler);
    DROP(sampler);
  }
  hr = ID3D11Device_CreateVertexShader(r->device, shaders[index].vs, shaders[index].vs_size, NULL, &p->vs);
  if (FAILED(hr)) return hr;
  hr = ID3D11Device_CreatePixelShader(r->device, shaders[index].ps, shaders[index].ps_size, NULL, &p->ps);
  if (FAILED(hr)) DROP(p->vs);
  return hr;
}

int32_t gpui_native_instances(Renderer *r, int32_t binding, const float *data, int32_t count) {
  UINT index = binding - 1;
  Pipeline *p = &r->pipelines[index];
  if (!p->vs && failed(create_pipeline(r, index), "create shaders")) return 0;
  if ((UINT)count > UINT_MAX / sizeof(float)) return 0;
  UINT bytes = count * sizeof(float);
  if (p->capacity < bytes) {
    D3D11_BUFFER_DESC desc = {0};
    desc.ByteWidth = max(bytes, 2 * p->capacity);
    desc.BindFlags = D3D11_BIND_SHADER_RESOURCE;
    desc.MiscFlags = D3D11_RESOURCE_MISC_BUFFER_ALLOW_RAW_VIEWS;
    ID3D11Buffer *buffer = NULL;
    HRESULT hr = ID3D11Device_CreateBuffer(r->device, &desc, NULL, &buffer);
    if (failed(hr, "instance buffer")) return 0;
    D3D11_SHADER_RESOURCE_VIEW_DESC raw = {0};
    raw.Format = DXGI_FORMAT_R32_TYPELESS;
    raw.ViewDimension = D3D11_SRV_DIMENSION_BUFFEREX;
    raw.BufferEx.NumElements = desc.ByteWidth / 4;
    raw.BufferEx.Flags = D3D11_BUFFEREX_SRV_FLAG_RAW;
    ID3D11ShaderResourceView *view = NULL;
    hr = ID3D11Device_CreateShaderResourceView(r->device, (ID3D11Resource *)buffer, &raw, &view);
    if (failed(hr, "instance view")) {
      DROP(buffer);
      return 0;
    }
    DROP(p->view);
    DROP(p->instances);
    p->instances = buffer;
    p->capacity = desc.ByteWidth;
    p->view = view;
    ID3D11DeviceContext_VSSetShaderResources(r->context, binding, 1, &view);
    ID3D11DeviceContext_PSSetShaderResources(r->context, binding, 1, &view);
  }
  // 同一图元种类每帧只上传一次。缓冲可大于本帧数据，不能读过 MoonBit 数组末尾。
  const D3D11_BOX range = {0, 0, 0, bytes, 1, 1};
  ID3D11DeviceContext_UpdateSubresource(r->context, (ID3D11Resource *)p->instances, 0, &range, data, 0, 0);
  return 1;
}

ID3D11ShaderResourceView *gpui_native_texture(Renderer *r, int32_t width, int32_t height,
                                              int32_t channels, int32_t levels) {
  if (width <= 0 || height <= 0 || levels <= 0) return NULL;
  D3D11_TEXTURE2D_DESC desc = {0};
  desc.Width = width;
  desc.Height = height;
  desc.MipLevels = levels;
  desc.ArraySize = desc.SampleDesc.Count = 1;
  desc.Format = channels == 1 ? DXGI_FORMAT_R8_UNORM : DXGI_FORMAT_R8G8B8A8_UNORM;
  desc.BindFlags = D3D11_BIND_SHADER_RESOURCE;
  ID3D11Texture2D *texture = NULL;
  HRESULT hr = ID3D11Device_CreateTexture2D(r->device, &desc, NULL, &texture);
  if (failed(hr, "texture")) return NULL;
  ID3D11ShaderResourceView *view = NULL;
  hr = ID3D11Device_CreateShaderResourceView(r->device, (ID3D11Resource *)texture, NULL, &view);
  DROP(texture);
  return failed(hr, "texture view") ? NULL : view;
}

int32_t gpui_native_write(Renderer *r, ID3D11ShaderResourceView *view, int32_t level, moonbit_bytes_t data) {
  ID3D11Resource *resource = NULL;
  ID3D11ShaderResourceView_GetResource(view, &resource);
  D3D11_TEXTURE2D_DESC desc;
  ID3D11Texture2D_GetDesc((ID3D11Texture2D *)resource, &desc);
  UINT pitch = max(1U, desc.Width >> level) * (desc.Format == DXGI_FORMAT_R8_UNORM ? 1 : 4);
  UINT rows = max(1U, desc.Height >> level);
  int valid = (UINT)Moonbit_array_length(data) == pitch * rows;
  if (valid) ID3D11DeviceContext_UpdateSubresource(r->context, resource, level, NULL, data, pitch, 0);
  DROP(resource);
  return valid;
}

void gpui_native_drop_texture(ID3D11ShaderResourceView *view) { DROP(view); }

static int prepare_attachment(Renderer *r, int i, UINT w, UINT h) {
  Attachment *a = &r->attachments[i];
  if ((i == 1 || i == 2) ? a->width >= w && a->height >= h : a->width == w && a->height == h) return 1;
  D3D11_TEXTURE2D_DESC desc = {0};
  desc.Width = w;
  desc.Height = h;
  desc.ArraySize = desc.MipLevels = desc.SampleDesc.Count = 1;
  desc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
  desc.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE;
  ID3D11Texture2D *texture = NULL;
  HRESULT hr = ID3D11Device_CreateTexture2D(r->device, &desc, NULL, &texture);
  if (failed(hr, "backdrop texture")) return 0;
  Attachment next = {NULL, NULL, w, h};
  hr = ID3D11Device_CreateRenderTargetView(r->device, (ID3D11Resource *)texture, NULL, &next.target);
  if (SUCCEEDED(hr))
    hr = ID3D11Device_CreateShaderResourceView(r->device, (ID3D11Resource *)texture, NULL, &next.view);
  DROP(texture);
  if (failed(hr, "backdrop views")) {
    DROP(next.target);
    return 0;
  }
  DROP(a->target);
  DROP(a->view);
  *a = next;
  return 1;
}

#include "attachments.h"

int32_t gpui_native_begin(Renderer *r, float red, float green, float blue, float alpha,
                          int32_t bw, int32_t bh, int32_t layers) {
  if (!prepare_attachments(r, r->width, r->height, bw, bh, layers)) return 0;
  ID3D11RenderTargetView *output = bw ? r->attachments[0].target : r->target;
  const float color[] = {red, green, blue, alpha};
  // Flip 模式每次 Present 都会解除后台缓冲的绑定。
  ID3D11DeviceContext_OMSetRenderTargets(r->context, 1, &output, NULL);
  ID3D11DeviceContext_ClearRenderTargetView(r->context, output, color);
  return 1;
}

void gpui_native_draw(Renderer *r, int32_t binding, ID3D11ShaderResourceView *texture,
                      uint32_t start, uint32_t count) {
  ID3D11DeviceContext *c = r->context;
  Pipeline *p = &r->pipelines[binding - 1];
  if (r->first_instance != start) {
    // SV_InstanceID 不含 StartInstanceLocation。Naga 在顶点阶段读取 b1.y。
    const UINT base[] = {0, start, 0, 0};
    ID3D11DeviceContext_UpdateSubresource(c, (ID3D11Resource *)r->batch, 0, NULL, base, 0, 0);
    r->first_instance = start;
  }
  ID3D11DeviceContext_VSSetShader(c, p->vs, NULL, 0);
  ID3D11DeviceContext_PSSetShader(c, p->ps, NULL, 0);
  if (texture) ID3D11DeviceContext_PSSetShaderResources(c, 0, 1, &texture);
  ID3D11DeviceContext_DrawInstanced(c, 4, count, 0, 0);
}

void gpui_native_filter(Renderer *r, int32_t src, int32_t dst, int32_t w, int32_t h,
                        int32_t index, int32_t load) {
  ID3D11DeviceContext *c = r->context;
  ID3D11ShaderResourceView *none = NULL;
  ID3D11DeviceContext_PSSetShaderResources(c, 0, 1, &none);
  ID3D11RenderTargetView *output = dst < 0 ? r->target : r->attachments[dst].target;
  ID3D11DeviceContext_OMSetRenderTargets(c, 1, &output, NULL);
  const D3D11_VIEWPORT viewport = {0, 0, (float)w, (float)h, 0, 1};
  ID3D11DeviceContext_RSSetViewports(c, 1, &viewport);
  if (!load) {
    const float clear[4] = {0};
    ID3D11DeviceContext_ClearRenderTargetView(c, output, clear);
  }
  if (src >= 0) gpui_native_draw(r, 7, r->attachments[src].view, index, 1);
}

uint32_t gpui_native_end(Renderer *r) {
  // 解除对最后一张图集或图片的引用，避免窗口静止时保留已删除的大图。
  ID3D11ShaderResourceView *none = NULL;
  ID3D11DeviceContext_PSSetShaderResources(r->context, 0, 1, &none);
  if (!r->swap) return 0;
  HRESULT hr = IDXGISwapChain1_Present(r->swap, 1, 0);
  return FAILED(hr) ? (uint32_t)hr : 0;
}

// 提交过的画面有没有失败：设备被移除后返回原因。Present 是同步的，没有需要等待的帧。
uint32_t gpui_native_frame_status(Renderer *r, int32_t wait) {
  (void)wait;
  HRESULT hr = ID3D11Device_GetDeviceRemovedReason(r->device);
  return FAILED(hr) ? (uint32_t)hr : 0;
}

void gpui_native_log(moonbit_bytes_t message) { fprintf(stderr, "%s\n", (const char *)message); }

moonbit_bytes_t gpui_native_read(Renderer *r) {
  D3D11_TEXTURE2D_DESC desc;
  ID3D11Texture2D_GetDesc(r->offscreen, &desc);
  desc.Usage = D3D11_USAGE_STAGING;
  desc.BindFlags = 0;
  desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
  ID3D11Texture2D *staging = NULL;
  HRESULT hr = ID3D11Device_CreateTexture2D(r->device, &desc, NULL, &staging);
  if (failed(hr, "readback texture")) return moonbit_empty_int8_array;
  ID3D11DeviceContext *c = r->context;
  ID3D11DeviceContext_CopyResource(c, (ID3D11Resource *)staging, (ID3D11Resource *)r->offscreen);
  D3D11_MAPPED_SUBRESOURCE map;
  hr = ID3D11DeviceContext_Map(c, (ID3D11Resource *)staging, 0, D3D11_MAP_READ, 0, &map);
  if (failed(hr, "readback")) {
    DROP(staging);
    return moonbit_empty_int8_array;
  }
  UINT stride = desc.Width * 4;
  moonbit_bytes_t result = moonbit_make_bytes_raw(stride * desc.Height);
  for (UINT y = 0; y < desc.Height; ++y)
    memcpy(result + y * stride, (const BYTE *)map.pData + y * map.RowPitch, stride);
  ID3D11DeviceContext_Unmap(c, (ID3D11Resource *)staging, 0);
  DROP(staging);
  return result;
}
#endif
