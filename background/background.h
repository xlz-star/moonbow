#ifndef GPUI_MBT_BACKGROUND_H
#define GPUI_MBT_BACKGROUND_H

#include <stddef.h>
#include <stdint.h>

// 后台任务的 C 接口，给其他包的 C 代码创建任务、读取结果用。
//
// 工作线程上只执行 `run`：它必须是纯 C 代码，不能调用 MoonBit 函数，也不能读写
// MoonBit 对象（MoonBit 的引用计数不是原子操作）。输入在创建任务时复制进 C
// 内存，结果写进 `data`，主线程取回任务后再转成 MoonBit 对象。

// 新建任务，返回 MoonBit 的 `@background.Job` 对象。只能在主线程上调用。
//
// `destroy` 释放 `data`：任务对象被 MoonBit 释放、任务被取消、或结果被丢弃时
// 调用，可能在主线程，也可能在工作线程上，所以同样只能是纯 C 代码。
void *gpui_bg_job_new(void (*run)(void *data), void (*destroy)(void *data),
                      void *data);

// `gpui_bg_job_new` 返回的、或 `Executor` 交回的任务对象的 `data`。任务已经
// 提交、还没交回时返回 NULL。只能在主线程上调用。
void *gpui_bg_job_data(void *job);

// 登记有任务完成或消息流有新消息时唤醒主线程事件循环的函数，在其他线程上
// 调用，只能是纯 C 函数。
void gpui_bg_set_waker(void (*waker)(void));

// ---- 消息流 ----
//
// C 线程（例如读子进程输出的线程）不断送出消息，主线程按顺序取走。每个流只有
// 一个生产者，最后调用一次 `gpui_bg_stream_finish`。和任务一样，生产者只能是
// 纯 C 代码。

typedef struct gpui_bg_stream gpui_bg_stream;

// 新建消息流，返回给生产者用的指针。
gpui_bg_stream *gpui_bg_stream_create(void);

// 包成 MoonBit 的 `@background.Stream` 对象。每个流调用一次，只能在主线程上、
// 交给生产者线程之前调用。MoonBit 释放这个对象后，之后推送的消息直接丢弃。
void *gpui_bg_stream_object(gpui_bg_stream *stream);

// 推送一条消息（复制 `data` 的 `len` 个字节），然后唤醒主线程事件循环。
void gpui_bg_stream_push(gpui_bg_stream *stream, const void *data, size_t len);

// 事先知道长度的大消息用这几个，省掉一次复制：新建之后写满 `gpui_bg_message_data` 指向的
// `len` 个字节，再推送出去；推送之后不能再碰它。不推送的要释放。
typedef struct gpui_bg_message gpui_bg_message;
gpui_bg_message *gpui_bg_message_new(size_t len);
uint8_t *gpui_bg_message_data(gpui_bg_message *message);
void gpui_bg_message_free(gpui_bg_message *message);
void gpui_bg_stream_push_message(gpui_bg_stream *stream, gpui_bg_message *message);

// 生产者结束：主线程取完剩下的消息后收到结束和 `code`。之后不能再使用 `stream`。
void gpui_bg_stream_finish(gpui_bg_stream *stream, int32_t code);

#endif
