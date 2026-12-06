# 第三方声明

## transitions.dev（参数参考）
Copyright (c) 2026 Jakub Antalik / Transitions.dev
许可：见 `refs/transitions.dev/LICENSE`（transitions 与 skills 为自定义许可，允许商业使用与修改，禁止作为竞品动效库再分发；工具链为 MIT）。
使用方式：仅参考 free 过渡的时长、缓动、位移、缩放、模糊等**参数**，用自有 Swift 代码实现（`HiDesign/Motion/MotionTD.swift`、`MotionTransitions.swift`）；不含 Pro 内容，不拷贝其 CSS 原文。详见 `docs/design/visual/motion-spec.md` 第 1 节与 `docs/design/ux-v4/00-spec.md` 第 9 节。

## Lucide（图标数据）
Copyright (c) Lucide Contributors; portions (c) Cole Bemis 2013-2022 (Feather).
许可：ISC。仅包含实际使用的图标。
生成脚本：`scripts/gen_icons.py`（lucide-static 1.85.0）。LICENSE 全文：

```
ISC License

Copyright (c) 2026 Lucide Icons and Contributors

Permission to use, copy, modify, and/or distribute this software for any
purpose with or without fee is hereby granted, provided that the above
copyright notice and this permission notice appear in all copies.

THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES
WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF
MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR
ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF
OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.

---

The following Lucide icons are derived from the Feather project:

airplay, alert-circle, alert-octagon, alert-triangle, aperture, arrow-down-circle, arrow-down-left, arrow-down-right, arrow-down, arrow-left-circle, arrow-left, arrow-right-circle, arrow-right, arrow-up-circle, arrow-up-left, arrow-up-right, arrow-up, at-sign, calendar, cast, check, chevron-down, chevron-left, chevron-right, chevron-up, chevrons-down, chevrons-left, chevrons-right, chevrons-up, circle, clipboard, clock, code, columns, command, compass, corner-down-left, corner-down-right, corner-left-down, corner-left-up, corner-right-down, corner-right-up, corner-up-left, corner-up-right, crosshair, database, divide-circle, divide-square, dollar-sign, download, external-link, feather, frown, hash, headphones, help-circle, info, italic, key, layout, life-buoy, link-2, link, loader, lock, log-in, log-out, maximize, meh, minimize, minimize-2, minus-circle, minus-square, minus, monitor, moon, more-horizontal, more-vertical, move, music, navigation-2, navigation, octagon, pause-circle, percent, plus-circle, plus-square, plus, power, radio, rss, search, server, share, shopping-bag, sidebar, smartphone, smile, square, table-2, tablet, target, terminal, trash-2, trash, triangle, tv, type, upload, x-circle, x-octagon, x-square, x, zoom-in, zoom-out

The MIT License (MIT) (for the icons listed above)

Copyright (c) 2013-present Cole Bemis

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## morphicons（图标变形思路与弹簧预设）
Copyright (c) 2026 Guillermo
许可：MIT。移植 snappy/smooth/bouncy 弹簧参数与路径插值思路（弧长采样、子路径配对、方向 / 起点对齐）。UX v4 增加的旋转感知对齐（Procrustes 式：chevron / plus-x 成对时整体旋转最短转向）是本项目自写的扩展，不来自 morphicons。
LICENSE 全文：

```
MIT License

Copyright (c) 2026 Guillermo

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## shadcn/ui（视觉语言参考）
Copyright (c) shadcn
许可：MIT。仅参考 new-york-v4 的令牌、组件结构与尺寸（Button、Badge、Item、Sidebar、Drawer、HoverCard、DropdownMenu、AlertDialog、Collapsible、Accordion、ToggleGroup、Command、Calendar、Field、InputOTP、Table、Progress、Spinner、Tooltip、Empty、Sonner 等），用 SwiftUI 自行实现，未拷贝其源码。

## lieflat-charts（图表与表格的风格参考；**不含任何代码**）
larashero3-dotcom/lieflat-charts，许可：PolyForm Noncommercial License 1.0.0。
使用方式：Style reference: lieflat-charts (PolyForm Noncommercial 1.0.0)。只借用其风格纪律与数值（灰阶梯、0.5–0.7 pt 发丝线、胶囊端、四件套：结论式标题 / 图例副标题 / 图 / 全大写来源线、揭示节奏），在 SwiftUI 里用 Swift Charts 与 Canvas 自行重写（`HiDesign/Charts/**`、`ShTable`）。未复制其代码、模板或 SVG，也未捆绑其字体与数据。
**需要产品方决策：PolyForm Noncommercial 禁止商业使用；在任何商业发布前，请确认「仅风格参考、不含代码」是否满足授权要求，或联系作者取得商业许可，或把图表风格换成自有设计。**

## UI 测试夹具照片 / UI test fixture photo

`App/UITests/Fixtures/photo-object.jpg`: "Red bicycle (Unsplash)", Wikimedia Commons, CC0 1.0 (public domain dedication), scaled to 960 px.
Used only by the UI test bundle (not shipped in the app). The other fixtures there (text screenshot, receipt, QR code) are drawn by us.

## Swift Charts（系统框架）
Apple 系统框架，不随应用捆绑；`HiHairlineLine` 与图表的可访问性描述使用它。

## Geist / Geist Mono（字体）

许可：SIL Open Font License 1.1，来源 npm 包 geist@1.9.2。随包捆绑于 Packages/HiDesign/Sources/HiDesign/Resources/Fonts（含 OFL-Geist.txt 全文）。仅捆绑 Regular/Medium 与 Mono Regular/Medium（字体 v2 只用 400 / 500，文档 35）。

## Agent Network / ANet 品牌资源

Assets/brand 中的 logo 为产品方自有品牌资源，非第三方许可内容。

## XLM-RoBERTa（隐私模型底座）

端侧隐私模型（privacy-codec，自有闭源）在 XLM-RoBERTa large 上微调，并使用其 SentencePiece 词表。
来源：https://huggingface.co/FacebookAI/xlm-roberta-large ，许可：MIT。

MIT License — Copyright (c) Facebook, Inc. and its affiliates.

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated
documentation files (the "Software"), to deal in the Software without restriction, including without limitation the
rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit
persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the
Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE
WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR
COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR
OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

## Gemma 3 270M（意图判别模型底座，Jev）/ Gemma 3 270M (intent decision model)

Gemma is provided under and subject to the Gemma Terms of Use found at gemma.ai/resources/terms

端侧意图判别模型 `HiIntent`（自有训练，闭源权重）是 Google Gemma 3 270M（指令微调版，镜像 `unsloth/gemma-3-270m-it`，原件 `google/gemma-3-270m-it`）的**修改版**，
按 Gemma Terms of Use 属于 Model Derivative。许可不是 OSI 开源许可，而是 Gemma Terms of Use（允许商用与再分发，条件见下）。
The on-device intent model `HiIntent` is a **modified** version of Gemma 3 270M (instruction-tuned; mirror `unsloth/gemma-3-270m-it`, original `google/gemma-3-270m-it`):
the vocabulary was pruned, only the first 10 of 18 transformer layers were kept and fine-tuned (LoRA merged) together with a classification head, and the result was converted to Core ML and quantised to 8 bit.
It classifies the user's message into one of seven modes; it does not generate text.

- Terms: https://ai.google.dev/gemma/terms （full text in `tools/jev/legal/GEMMA-TERMS-OF-USE.txt`, last modified 2026-04-01 on the page we copied it from）
- Prohibited Use Policy: https://ai.google.dev/gemma/prohibited_use_policy （full text in `tools/jev/legal/GEMMA-PROHIBITED-USE-POLICY.txt`）
- Use restriction pass-through (Terms 3.1 / 3.2). Anyone who uses this model, in this app or elsewhere, must not use it, or allow others to use it, for the restricted uses in the Gemma Prohibited Use Policy or in violation of applicable laws. This restriction is part of the app's terms of use.
- Modified files carry this notice: the files `HiIntent.mlpackage`, `tokenizer.json` and `jev.json` are modified from the original Gemma 3 270M as described above.
- The model package shipped in the app bundle (`HiIntent/`) carries `NOTICE.txt` (the required one-line notice), `GEMMA-TERMS-OF-USE.txt` and `GEMMA-PROHIBITED-USE-POLICY.txt` next to the weights (assembled from `tools/jev/legal/` by `scripts/fetch-models.sh`).
- Google claims no rights in the model's outputs; this model's outputs are only class probabilities used inside the app.
- Gemma and the Google name are Google trademarks; nothing here suggests endorsement by Google.

What the closed-source app must do to comply (summary, not legal advice; the lead should have counsel read the Terms):
1. Ship the Notice file with the weights (done through the model folder) and give users a copy of the Terms (in-app Licences screen shows the notice and the link; the full text is in the bundle folder).
2. Put the Prohibited Use Policy restriction into the enforceable terms users accept (the app's Terms of Use / EULA must say users may not use the model in ways the Policy forbids) and tell users the model is subject to it. The in-app Licences screen is notice, not the contract: the Terms of Use itself needs the clause.
3. Keep the "modified" statement with the files. Do not use Google's name or the Gemma name as the product name or to suggest endorsement.
4. The app code and the rest of the product stay closed: the Terms apply to the model files (Model Derivatives), not to code that calls them, and permit additional terms that do not conflict with the Terms.
5. If the model is ever re-trained from Gemma outputs only (distillation) or swapped for another Gemma size, it is a Model Derivative too; re-check the Appendix list of covered models and the version of the Terms on each model update (Google may update Gemma and may restrict use it believes violates the Terms; the Terms can be terminated for breach, which requires deleting all copies).

## Smart Turn v3.2（话轮结束判断模型，计划用于引导式听写）

Weights and model code: pipecat-ai/smart-turn（https://github.com/pipecat-ai/smart-turn ，commit `4e12f2bb`）与 pipecat-ai/smart-turn-v3
（https://huggingface.co/pipecat-ai/smart-turn-v3 ，revision `f766f81d`），Copyright (c) 2024-2025, Daily。许可：BSD 2-Clause。
网络为 Whisper Tiny 编码器（OpenAI 开放权重）+ 注意力池化头，由 Daily 在 CC-BY-4.0 的 smart-turn 数据集上微调
（数据贡献方：Pipecat team、Liva AI、Midcentury、MundoAI，以及 freesound CC-0 背景噪声）。
我们的使用：`tools/turn` 把官方 fp32 权重转换为 Core ML（fp16 / int8 权重量化），只做转换与评测，不改结构。
评测集 pipecat-ai/smart-turn-data-v3.2-test：CC-BY-4.0。模型包不进 git，位置与校验见 `tools/turn/README.md`。
未使用 Qwen-Audio-Jev（权重为 CC BY-NC-SA）。

```
BSD 2-Clause License

Copyright (c) 2024–2025, Daily

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are met:

1. Redistributions of source code must retain the above copyright notice, this
   list of conditions and the following disclaimer.

2. Redistributions in binary form must reproduce the above copyright notice,
   this list of conditions and the following disclaimer in the documentation
   and/or other materials provided with the distribution.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE
FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR
SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER
CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY,
OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```
