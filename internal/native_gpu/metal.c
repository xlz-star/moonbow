#ifdef __APPLE__
#include <TargetConditionals.h>
#if TARGET_OS_IPHONE
// iOS、iPadOS 和模拟器：普通 UIView，Metal 图层作为其图层的子图层。
#import <UIKit/UIKit.h>
typedef UIView PlatformView;
#else
#import <AppKit/AppKit.h>
typedef NSView PlatformView;
#endif
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#include "moonbit.h"
#include "metal_shaders.h"
#include "waker.h"

// 顺序与 WGSL 里 storage buffer 的绑定号一致，从 1 开始。
enum { kFrames = 3, kKinds = 10 };
static NSString *const names[kKinds] = {
    @"quad", @"shadow", @"sprite", @"poly_sprite", @"image", @"path_sprite", @"backdrop",
    @"gradient_quad", @"gradient_sprite", @"path"};

typedef struct {
  id<MTLCommandBuffer> pending;
  id<MTLBuffer> data[kKinds];
  uint32_t sizes[kKinds];
} Frame;

typedef id<MTLTexture> Attachment;

typedef struct {
  id<MTLDevice> device;
  id<MTLCommandQueue> queue;
  id<MTLLibrary> library;
  id<MTLRenderPipelineState> pipelines[kKinds];
  id<MTLSamplerState> sampler;
  PlatformView *view;
  CAMetalLayer *layer;
  id<MTLTexture> offscreen;
  Attachment *attachments;
  int capacity;
  Frame frames[kFrames];
  unsigned current;
  // 仅在 begin 到 end 之间使用，自动释放池包含 drawable 和编码器。
  NSAutoreleasePool *pool;
  id<CAMetalDrawable> drawable;
  id<MTLRenderCommandEncoder> encoder;
} Renderer;

void gpui_native_release(Renderer *r) {
  [r->layer removeFromSuperlayer];
  [r->layer release];
  [r->view release];
  [r->offscreen release];
  for (int i = 0; i < r->capacity; i++) [r->attachments[i] release];
  free(r->attachments);
  for (int i = 0; i < kFrames; i++) {
    // 已提交的命令缓冲会自行保留 GPU 使用中的资源。
    [r->frames[i].pending release];
    for (int j = 0; j < kKinds; j++) [r->frames[i].data[j] release];
  }
  for (int j = 0; j < kKinds; j++) [r->pipelines[j] release];
  [r->sampler release];
  [r->library release];
  [r->queue release];
  [r->device release];
  free(r);
}

// 视图的缩放系数：图层的 contentsScale 要与调用方换算物理像素用的系数一致。
static CGFloat view_scale(PlatformView *view) {
#if TARGET_OS_IPHONE
  // 视图不在窗口里时没有显示环境可参照，退回视图自身的系数，仍无效就按 1。
  CGFloat scale = view.traitCollection.displayScale;
  if (scale <= 0) scale = view.contentScaleFactor;
  return scale > 0 ? scale : 1;
#else
  return [view convertSizeToBacking:NSMakeSize(1, 1)].width;
#endif
}

// 图层放在最底下，子视图（输入代理、覆盖层、原生视图）始终显示在 GPU 画面之上。出错后重建时
// 子视图已经在了，不能加到最上面。
static void attach_layer(Renderer *r) {
  [r->view.layer insertSublayer:r->layer atIndex:0];
}

// handle 是 NSView* 或 UIView* 的整数值，为 0 时用一张可读回的纹理走相同的绘制路径，
// 供像素对照测试使用。`transparent` 非 0 时图层带透明度（颜色已预乘），没画到的地方透出后面的窗口。
Renderer *gpui_native_new(uint64_t handle, int32_t transparent) {
  @autoreleasepool {
    PlatformView *view = (PlatformView *)(uintptr_t)handle;
    if (view && ![NSThread isMainThread]) return NULL;
    Renderer *r = calloc(1, sizeof(*r));
    if (!r) return NULL;
    r->device = MTLCreateSystemDefaultDevice();
    r->queue = [r->device newCommandQueueWithMaxCommandBufferCount:kFrames];
    if (!r->queue) {
      gpui_native_release(r);
      return NULL;
    }
    if (view) {
#if !TARGET_OS_IPHONE
      view.wantsLayer = YES;
#endif
      if (!view.layer) {
        gpui_native_release(r);
        return NULL;
      }
      r->view = [view retain];
      r->layer = [[CAMetalLayer alloc] init];
      r->layer.device = r->device;
      r->layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
      r->layer.opaque = !transparent;
      r->layer.framebufferOnly = YES;
      r->layer.maximumDrawableCount = kFrames;
#if TARGET_OS_IPHONE
      // 改尺寸后旧画面和新图层可能差一帧，默认的填满会把它拉伸；改成原大小靠左上。UIKit 的
      // 图层上下翻转，BottomLeft 才是左上。macOS 在 platform/macos_native.c 里设。
      r->layer.contentsGravity = kCAGravityBottomLeft;
#endif
      attach_layer(r);
    }
    return r;
  }
}

int32_t gpui_native_resize(Renderer *r, uint32_t width, uint32_t height) {
  @autoreleasepool {
    if (r->layer) {
      [CATransaction begin];
      [CATransaction setDisableActions:YES];
      if (r->layer.superlayer != r->view.layer) attach_layer(r);
      r->layer.frame = r->view.bounds;
      r->layer.contentsScale = view_scale(r->view);
      r->layer.drawableSize = CGSizeMake(width, height);
      [CATransaction commit];
    } else {
      MTLTextureDescriptor *desc = [MTLTextureDescriptor
          texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
          width:width height:height mipmapped:NO];
      desc.usage = MTLTextureUsageRenderTarget;
      desc.storageMode = MTLStorageModeShared;
      id<MTLTexture> next = [r->device newTextureWithDescriptor:desc];
      if (!next) return 0;
      [r->offscreen release];
      r->offscreen = next;
    }
    return 1;
  }
}

// 仅清屏的窗口不需要着色器。首批图元到来时再编译。
static BOOL ensure_library(Renderer *r) {
    if (r->library) return YES;
    NSError *error = nil;
    MTLCompileOptions *options = [[MTLCompileOptions alloc] init];
    // 与 wgpu-hal 的语言版本及顶点位置精度设置一致，避免边缘像素的舍入差异。
#if TARGET_OS_IPHONE
    if (@available(iOS 18.0, *)) options.languageVersion = MTLLanguageVersion3_2;
    else if (@available(iOS 17.0, *)) options.languageVersion = MTLLanguageVersion3_1;
    else if (@available(iOS 16.0, *)) options.languageVersion = MTLLanguageVersion3_0;
    else if (@available(iOS 15.0, *)) options.languageVersion = MTLLanguageVersion2_4;
    else if (@available(iOS 14.0, *)) options.languageVersion = MTLLanguageVersion2_3;
    if (@available(iOS 13.0, *)) options.preserveInvariance = YES;
#else
    if (@available(macOS 15.0, *)) options.languageVersion = MTLLanguageVersion3_2;
    else if (@available(macOS 14.0, *)) options.languageVersion = MTLLanguageVersion3_1;
    else if (@available(macOS 13.0, *)) options.languageVersion = MTLLanguageVersion3_0;
    else if (@available(macOS 12.0, *)) options.languageVersion = MTLLanguageVersion2_4;
    else if (@available(macOS 11.0, *)) options.languageVersion = MTLLanguageVersion2_3;
    if (@available(macOS 11.0, *)) options.preserveInvariance = YES;
#endif
    r->library = [r->device newLibraryWithSource:[NSString stringWithUTF8String:gpui_msl]
                                       options:options error:&error];
    [options release];
    if (!r->library) NSLog(@"Moonbow Metal: %@", error);
    return r->library != nil;
}

static id<MTLRenderPipelineState> pipeline(Renderer *r, int index) {
  @autoreleasepool {
    if (!ensure_library(r)) return nil;
    MTLRenderPipelineDescriptor *desc = [[MTLRenderPipelineDescriptor alloc] init];
    id<MTLFunction> vertex = [r->library newFunctionWithName:[@"vs_" stringByAppendingString:names[index]]];
    id<MTLFunction> fragment = [r->library newFunctionWithName:[@"fs_" stringByAppendingString:names[index]]];
    desc.vertexFunction = vertex;
    desc.fragmentFunction = fragment;
    [vertex release];
    [fragment release];
    MTLRenderPipelineColorAttachmentDescriptor *color = desc.colorAttachments[0];
    color.pixelFormat = r->layer ? MTLPixelFormatBGRA8Unorm : MTLPixelFormatRGBA8Unorm;
    color.blendingEnabled = YES;
    color.sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
    color.sourceAlphaBlendFactor = MTLBlendFactorOne;
    color.destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    color.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    NSError *error = nil;
    id<MTLRenderPipelineState> state = [r->device newRenderPipelineStateWithDescriptor:desc error:&error];
    [desc release];
    if (!state) NSLog(@"Moonbow Metal %@: %@", names[index], error);
    return state;
  }
}

// 这一帧执行失败时丢掉它的命令缓冲，返回非零的错误码。没有提交过、还在执行的都不算失败。
static uint32_t frame_error(Frame *frame) {
  if (frame->pending.status != MTLCommandBufferStatusError) return 0;
  NSError *error = frame->pending.error;
  uint32_t code = error.code ? (uint32_t)error.code : MTLCommandBufferErrorInternal;
#if TARGET_OS_IPHONE
  // 应用进入后台后提交的命令缓冲会被系统拒绝。丢掉这一帧即可，回到前台后重绘。
  if ([error.domain isEqualToString:MTLCommandBufferErrorDomain] && error.code == MTLCommandBufferErrorNotPermitted)
    code = 0;
#endif
  if (code) NSLog(@"Moonbow Metal: %@", error);
  [frame->pending release];
  frame->pending = nil;
  return code;
}

// 只在回到同一个槽位、GPU 还没读完时等待。未变化的场景无需创建新帧。
int32_t gpui_native_prepare(Renderer *r) {
  Frame *frame = &r->frames[r->current];
  [frame->pending waitUntilCompleted];
  if (frame_error(frame)) return 0;
  [frame->pending release];
  frame->pending = nil;
  memset(frame->sizes, 0, sizeof(frame->sizes));
  return 1;
}

int32_t gpui_native_instances(Renderer *r, int32_t binding, const float *data, int32_t count) {
  int index = binding - 1;
  if (!r->pipelines[index]) {
    r->pipelines[index] = pipeline(r, index);
    if (!r->pipelines[index]) return 0;
  }
  if ((binding == 5 || binding == 7) && !r->sampler) {
    MTLSamplerDescriptor *desc = [[MTLSamplerDescriptor alloc] init];
    desc.minFilter = desc.magFilter = MTLSamplerMinMagFilterLinear;
    desc.mipFilter = MTLSamplerMipFilterLinear;
    r->sampler = [r->device newSamplerStateWithDescriptor:desc];
    [desc release];
    if (!r->sampler) return 0;
  }
  Frame *frame = &r->frames[r->current];
  NSUInteger length = sizeof(float) * count;
  id<MTLBuffer> buffer = frame->data[index];
  if (buffer.length < length) {
    NSUInteger capacity = MAX(length, 2 * buffer.length);
    buffer = [r->device newBufferWithLength:capacity options:MTLResourceStorageModeShared];
    if (!buffer) return 0;
    [frame->data[index] release];
    frame->data[index] = buffer;
  }
  memcpy(buffer.contents, data, length);
  frame->sizes[index] = (uint32_t)length;
  return 1;
}

// 变动时新建纹理，不能向上一帧 GPU 仍在采样的纹理写入。
id<MTLTexture> gpui_native_texture(Renderer *r, int32_t w, int32_t h, int32_t channels, int32_t levels) {
  if (w <= 0 || h <= 0 || levels <= 0 || levels > 32 - __builtin_clz((unsigned)MAX(w, h))) return nil;
  @autoreleasepool {
    MTLPixelFormat format = channels == 1 ? MTLPixelFormatR8Unorm : MTLPixelFormatRGBA8Unorm;
    MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format
        width:w height:h mipmapped:levels > 1];
    desc.mipmapLevelCount = levels;
    desc.usage = MTLTextureUsageShaderRead;
    return [r->device newTextureWithDescriptor:desc];
  }
}

int32_t gpui_native_write(Renderer *r, id<MTLTexture> texture, int32_t level, moonbit_bytes_t data) {
  (void)r;
  NSUInteger w = MAX(1UL, texture.width >> level);
  NSUInteger h = MAX(1UL, texture.height >> level);
  NSUInteger stride = w * (texture.pixelFormat == MTLPixelFormatR8Unorm ? 1 : 4);
  if (Moonbit_array_length(data) != h * stride) return 0;
  [texture replaceRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:level withBytes:data bytesPerRow:stride];
  return 1;
}

void gpui_native_drop_texture(id<MTLTexture> texture) { [texture release]; }

static BOOL prepare_attachment(Renderer *r, int i, NSUInteger w, NSUInteger h) {
  id<MTLTexture> old = r->attachments[i];
  if ((i == 1 || i == 2) ? old.width >= w && old.height >= h : old.width == w && old.height == h) return YES;
  MTLPixelFormat format = r->layer ? r->drawable.texture.pixelFormat : r->offscreen.pixelFormat;
  MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format
      width:w height:h mipmapped:NO];
  desc.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
  desc.storageMode = MTLStorageModePrivate;
  id<MTLTexture> next = [r->device newTextureWithDescriptor:desc];
  if (!next) return NO;
  [old release];
  r->attachments[i] = next;
  return YES;
}

#include "attachments.h"

static void bind_frame(Renderer *r, NSUInteger width, NSUInteger height) {
  Frame *frame = &r->frames[r->current];
  float viewport[4] = {width, height, 0, 0};
  [r->encoder setVertexBytes:viewport length:sizeof(viewport) atIndex:0];
  [r->encoder setVertexBytes:frame->sizes length:sizeof(frame->sizes) atIndex:2];
  [r->encoder setFragmentBytes:frame->sizes length:sizeof(frame->sizes) atIndex:2];
  if (r->sampler) [r->encoder setFragmentSamplerState:r->sampler atIndex:0];
}

int32_t gpui_native_begin(Renderer *r, float red, float green, float blue, float alpha,
                          int32_t bw, int32_t bh, int32_t layers) {
  // 已提交的命令缓冲保留正在使用的纹理。面板收起后不再持有整窗大小的临时图层。
  for (int i = 0; i < r->capacity; i++) {
    if ((i < 3 && !bw) || i >= 3 + layers) {
      [r->attachments[i] release];
      r->attachments[i] = nil;
    }
  }
  r->pool = [[NSAutoreleasePool alloc] init];
  r->drawable = [r->layer nextDrawable];
  id<MTLTexture> target = r->layer ? r->drawable.texture : r->offscreen;
  if (!target || !prepare_attachments(r, target.width, target.height, bw, bh, layers)) {
    [r->pool drain];
    return 0;
  }
  MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
  pass.colorAttachments[0].texture = bw ? r->attachments[0] : target;
  pass.colorAttachments[0].loadAction = MTLLoadActionClear;
  pass.colorAttachments[0].clearColor = MTLClearColorMake(red, green, blue, alpha);
  pass.colorAttachments[0].storeAction = MTLStoreActionStore;
  Frame *frame = &r->frames[r->current];
  id<MTLCommandBuffer> commands = [r->queue commandBuffer];
  r->encoder = [commands renderCommandEncoderWithDescriptor:pass];
  if (!r->encoder) {
    [r->pool drain];
    return 0;
  }
  frame->pending = [commands retain];
  bind_frame(r, target.width, target.height);
  return 1;
}

void gpui_native_draw(Renderer *r, int32_t binding, id<MTLTexture> texture, int32_t start, int32_t count) {
  int index = binding - 1;
  id<MTLBuffer> data = r->frames[r->current].data[index];
  [r->encoder setRenderPipelineState:r->pipelines[index]];
  [r->encoder setVertexBuffer:data offset:0 atIndex:1];
  [r->encoder setFragmentBuffer:data offset:0 atIndex:1];
  if (texture) [r->encoder setFragmentTexture:texture atIndex:0];
  [r->encoder drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4
              instanceCount:count baseInstance:start];
}

void gpui_native_filter(Renderer *r, int32_t src, int32_t dst, int32_t w, int32_t h,
                        int32_t index, int32_t load) {
  [r->encoder endEncoding];
  MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
  id<MTLTexture> target = r->layer ? r->drawable.texture : r->offscreen;
  pass.colorAttachments[0].texture = dst < 0 ? target : r->attachments[dst];
  pass.colorAttachments[0].loadAction = load ? MTLLoadActionLoad : MTLLoadActionClear;
  pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0);
  pass.colorAttachments[0].storeAction = MTLStoreActionStore;
  r->encoder = [r->frames[r->current].pending renderCommandEncoderWithDescriptor:pass];
  [r->encoder setViewport:(MTLViewport){0, 0, w, h, 0, 1}];
  bind_frame(r, target.width, target.height);
  if (src >= 0) gpui_native_draw(r, 7, r->attachments[src], index, 1);
}

// 静止的窗口没有下一帧来发现执行失败，由完成回调唤醒主线程。不捕获变量的块是全局的，每帧不分配。
static void (^const report_failure)(id<MTLCommandBuffer>) = ^(id<MTLCommandBuffer> commands) {
  if (commands.status == MTLCommandBufferStatusError) gpui_native_wake();
};

uint32_t gpui_native_end(Renderer *r) {
  [r->encoder endEncoding];
  id<MTLCommandBuffer> commands = r->frames[r->current].pending;
  if (r->drawable) [commands presentDrawable:r->drawable];
  [commands addCompletedHandler:report_failure];
  [commands commit];
  r->current = (r->current + 1) % kFrames;
  r->encoder = nil;
  r->drawable = nil;
  [r->pool drain];
  r->pool = nil;
  return 0;
}

// 已提交的帧里有执行失败的就返回错误码。`wait` 为真时先等它们全部执行完。
uint32_t gpui_native_frame_status(Renderer *r, int32_t wait) {
  for (int i = 0; i < kFrames; i++) {
    Frame *frame = &r->frames[i];
    if (wait) [frame->pending waitUntilCompleted];
    uint32_t error = frame_error(frame);
    if (error) return error;
  }
  return 0;
}

void gpui_native_log(moonbit_bytes_t message) { NSLog(@"%s", (const char *)message); }

moonbit_bytes_t gpui_native_read(Renderer *r) {
  id<MTLCommandBuffer> commands = r->frames[(r->current + kFrames - 1) % kFrames].pending;
  [commands waitUntilCompleted];
  if (commands.status != MTLCommandBufferStatusCompleted) return moonbit_empty_int8_array;
  id<MTLTexture> target = r->offscreen;
  NSUInteger stride = target.width * 4;
  if (stride * target.height > INT32_MAX) return moonbit_empty_int8_array;
  moonbit_bytes_t pixels = moonbit_make_bytes_raw((int32_t)(stride * target.height));
  [target getBytes:pixels bytesPerRow:stride fromRegion:MTLRegionMake2D(0, 0, target.width, target.height) mipmapLevel:0];
  return pixels;
}
#endif
