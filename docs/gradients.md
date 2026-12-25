# 渐变

```mbt nocheck
let stops = [
  @scene.linear_color_stop(@scene.rgb(0xFDE68AU), 0.0),
  @scene.linear_color_stop(@scene.rgb(0xFB7185U), 0.55),
  @scene.linear_color_stop(@scene.rgb(0x4C1D95U), 1.0),
]
@ui.div().bg(@scene.linear_gradient_stops(90.0, stops)) // 自左向右
@ui.div().bg(@scene.radial_gradient(stops)) // 从中心向外
@ui.div().bg(@scene.sweep_gradient(stops)) // 绕中心转一圈
@ui.div().text_gradient(@scene.linear_gradient_stops(90.0, stops)).child("标题")
```

| 函数 | 说明 |
| --- | --- |
| `linear_gradient(角度, 起点, 终点)` | 两个色标的线性渐变 |
| `linear_gradient_stops(角度, 色标)` | 多个色标。角度 0 自下向上，顺时针增大，90 自左向右 |
| `radial_gradient(色标, center_x?, center_y?, radius?)` | 色标位置 0 在中心、1 在半径处。中心是框里的相对位置，默认正中 |
| `sweep_gradient(色标, center_x?, center_y?, angle?)` | 位置 0 在 `angle` 度的方向（0 度朝上），顺时针一圈回到 1 |

`radius` 是 `Circle(短边的倍数)` 或 `Ellipse(宽的倍数, 高的倍数)`，默认 `Ellipse(0.5, 0.5)`，正好碰到四边。

色标按顺序给，位置只增不减：比前一个小的按前一个的位置算；相邻两个位置相同是一条硬边，可以画条纹和饼图。第一个之前、最后一个之后是两头色标的颜色。最多 256 个，多出来的忽略。

默认在 sRGB 编码值上插值，`.color_space(Oklab)` 换成 Oklab。`.opacity(0.5)`、`.map_colors(f)` 作用于每个色标。

## 能用在哪里

- `bg`，以及 `hover`、`active`、`focus` 等状态里的 `bg`：渐变相对元素的框，圆角、边框照常。边框颜色只能是纯色。
- `Window::paint_path`：渐变相对路径的包围盒，描边的宽度也算在内。
- `Div::text_gradient`：由子孙的文字继承，渐变相对每个文字元素里整段文字的外框，下划线、删除线用同一个渐变。里面另设了 `text_color` 的部分、富文本里另设颜色的区间和 emoji 不变；图标和状态样式改了的文字颜色用纯色。

## 后端和开销

Metal、D3D11、OpenGL ES、wgpu 和 WebGPU 用同一份 WGSL 生成的着色器。Canvas2D 用画布自带的渐变，没有抖动；Oklab 渐变把每两个色标之间分成 16 小段近似，双色的 Oklab 线性渐变按 sRGB 插值。

双色线性渐变和纯色走普通矩形的管线。其余渐变走单独的管线，每个图元 256 字节，每 8 个色标再占 256 字节；共用同一份色标的相邻图元只上传一次。
