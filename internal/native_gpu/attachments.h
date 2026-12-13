#pragma once
#include <stdlib.h>
#include <string.h>

// 与 BlurPlan 编号一致。根纹理和滤镜工作区仅在需要采样背景时分配。
// 同深度图层复用同一附件，逐层清空。重分配失败时保留原资源以便释放。
static int prepare_attachments(Renderer *r, int width, int height, int bw, int bh, int layers) {
  if (!bw && !layers) return 1;
  int count = 3 + layers;
  if (count > r->capacity) {
    Attachment *next = realloc(r->attachments, sizeof(*next) * count);
    if (!next) return 0;
    memset(next + r->capacity, 0, sizeof(*next) * (count - r->capacity));
    r->attachments = next;
    r->capacity = count;
  }
  if (bw && (!prepare_attachment(r, 0, width, height) ||
             !prepare_attachment(r, 1, bw, bh) || !prepare_attachment(r, 2, bw, bh))) return 0;
  for (int i = 3; i < count; ++i) {
    if (!prepare_attachment(r, i, width, height)) return 0;
  }
  return 1;
}
