---
# 这些注释与分隔符由编辑器原样保留。
title: "Taro 编辑器内核"
author: Azusa
tags: [markdown, tiptap, macOS]
published: false
---
# Taro 编辑器内核

一份兼顾写作体验与源码保真的 Markdown 文档。支持 **粗体**、*斜体*、~~删除线~~、`inline code`，以及 [设计文档](https://tiptap.dev/docs/editor/getting-started/overview)。

> 好的编辑器不该替作者决定文件该长什么样。
> 它只在需要时提供帮助，并把原始文本完整交还。

## 列表与嵌套代码

- ```python
  devices = ["东门", "机房"]
  for device in devices:
      print(f"检查：{device}")
  ```
- 列表项中的围栏代码与正文保持同级。

1. 核对巡检范围。
   1. 验证配置。
      - 用 Go 记录加载结果。

        ```go
        package main

        import "fmt"

        func main() {
            fmt.Println("配置已加载")
        }
        ```
2. 汇总结果，保留原始文件风格。

### 语法高亮

```ts
interface DocumentState {
  mode: "wysiwyg" | "readonly" | "source";
  dirty: boolean;
}

export const isClean = (state: DocumentState) => !state.dirty;
```

## 表格与任务


| 模块          | 能力         | 状态  |
| :----------- | :---------- | :---: |
| Markdown    | 列表、围栏、表格往返 | 完成  |
| Frontmatter | 原始切片与元数据   | 完成  |
| Bridge      | 三态、查找、外部重载 | 验证中 |


- [x] 零编辑返回磁盘原文
- [x] Undo 回到 clean baseline
- [ ] 宿主接入后复核异步书签
  - [x] docVersion 拒绝过期操作

### 相对资源与特殊语法

![抽象的山谷插图](./sample-image.svg "相对路径保持不变")

行内公式 $E = mc^2$ 与脚注引用[^editor]都应保留源码。

$$
\int_0^1 x^2\,dx = \frac{1}{3}
$$

```mermaid
flowchart LR
  Disk -->|raw baseline| Editor
  Editor -->|Markdown| Disk
```

<div class="callout" data-source="preserved">
  原始 HTML 块在编辑其他段落后仍然存在。
</div>

[^editor]: 脚注定义的第一行。
  续行与原始标记同样属于保源范围。

#### 克制的排版

浅色与深色主题共享同一组语义变量；代码、引用、查找高亮和任务复选框都拥有清晰但不过分抢眼的状态。
