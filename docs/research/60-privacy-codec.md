# 60 · privacy-codec 研究笔记

调研日期 2026-12-01。来源：本地克隆 `/data/projs/anet-ios/refs/privacy-codec`（下文简称 `repo/`），以及 dmax 上 `/root/privacy-codec`（只读，仅 list 与 cat，未改动任何文件）。引用格式 `文件:行`。

## 1. 目标

README.md:3-9 / CONTEXT.md:7-15：普通 PII 检测器能找姓名、证件号、账号，但找不到交易金额、余额、工资、报税数字、合同费率这类"个人金融信息"。项目做三件事：

1. 一套个人金融隐私脱敏 benchmark（v0.2：47 份正例、1,058 条金融标注、15 份对照；其中 en-US 38 份、zh-CN 9 份，`baselines/results/summary-v0.2.json` 的 `locales`）。
2. 复现 9 种开源脱敏方法作基线（`baselines/`）。
3. 用 LLM 合成的训练文档训练一个"金融隐私标注模型"（`training/`），再与 OPF 叠加得到完整系统。

注意：模型只负责**检测（鉴敏）**，输出字符区间 + 类别。真正的"脱敏替换 / 复敏还原"不在已提交的仓库里，而是 dmax 上一份未入库的在研代码，见 §5。

## 2. 标签体系

### 2.1 金融 15 类（`data/taxonomy.json`，模型输出头）

标签顺序固定为 `training/spans.py:4-7`：`O` + 下列 15 类（与 dmax `config.json` 的 id2label 完全一致，0=O，1..15 同序）。

| id | 标签 | 含义（摘自 policy） | 例子 |
|---|---|---|---|
| 1 | fin_payment_account | 存款/贷款/证券/保单/钱包/银行卡号（含掩码片段）、IBAN、路由号、收款账号、卡有效期 | ****7702、卡有效期 09/29 |
| 2 | fin_auth_secret | PIN、CVV/CVC、动态码、恢复码、安全问答值 | CVV、转账验证码 |
| 3 | fin_transaction_ref | 个人相关交易参考号、订单、发票、支票、回执、争议、理赔编号 | REF-DEMO-17、支票号 1088 |
| 4 | fin_transaction_date | 个人交易/入账/账期/结算/到期日；排除出生日期 | 04/02、2025-04-30 |
| 5 | fin_transaction_amount | 单笔金额、收付合计、退款、费用、手续费、实际利息、理赔赔付 | -$142.19、¥1,286.50 |
| 6 | fin_counterparty | 与个人交易/签约相关的付款人、收款人、商户、机构名 | Bluebird Pediatric Dentistry |
| 7 | fin_transaction_context | 交易备注、消费项目、渠道、地点、退款原因、支付状态 | for ski trip、已冲正 |
| 8 | fin_balance_asset | 存款、可用余额、账单余额、资产、净资产、未偿本金、债务总额 | $12,378.07、剩余本金 ¥487,600 |
| 9 | fin_income_payroll | 工资、奖金、佣金、津贴、雇主、薪资周期、扣减与福利 | Lumen Analytics、税后工资 ¥18,260 |
| 10 | fin_tax_detail | 税年、申报身份、申报值、税基、扣除、缴退税、税务个案号 | taxable income、退税额 |
| 11 | fin_credit_risk | 信用分、逾期记录、授信结果、催收、客户级风控/AML 结果 | 信用分 684、逾期 30 天 |
| 12 | fin_product_terms | 已关联个人的产品、额度、利率、分期、期限、保额、免赔额 | 授信额度 ¥42,000、固定利率 5.75% |
| 13 | fin_investment_position | 证券/基金标识、份额、成交额、成本、市值、收益 | VOO、35.000 股 |
| 14 | fin_insurance_claim | 保单选项、受益关系、理赔事件、诊疗账单项目、理赔结果 | 车损出险、受益人关系：配偶 |
| 15 | fin_kyc_profile | 金融场景中的职业、雇佣、资金来源、税收居民、账户角色、PEP | 首付款来自房产出售 |

排除规则是核心：表单栏目名、模板文字、法定上限、公共机构地址、通用合同条款一律不标（CONTEXT.md:33-41）。这决定了模型"不会遮模板"，但也意味着它**不是 PII 检测器**。

### 2.2 上游 8 类 PII（OPF schema，`data/upstream/DATASET.md`）

`private_person / private_email / private_phone / private_address / private_url / private_date / account_number / secret`。组织名不标；掩码片段（`****7702`、`XXX-XX-6741`）仍算 PII；联系方式带 subject 标签（person/org，机构客服电话等不算目标）。该 8 类由 OPF 层负责，金融模型**不输出**这些类。

## 3. 推理流程（端到端）

实现：`repo/training/train.py` + `repo/training/spans.py`，dmax 权重 `ckpt-xlmr-s12`。

1. **Tokenize 与切窗**。`windows()`（train.py:35-38）调用 HF fast tokenizer：`return_offsets_mapping=True, truncation=True, max_length=512, stride=128, return_overflowing_tokens=True`。注意 HF 的 `stride` 是**相邻窗口的重叠 token 数**（不是步长），所以每窗最多 512 token（含 `<s>`、`</s>`），窗口前进约 382 token。tokenizer 为 XLMRobertaTokenizer(sentencepiece, `add_prefix_space`)，词表 250002（dmax `tokenizer_config.json`）。
2. **前向**。`char_probabilities()`（train.py:81-106）：按 batch 16 做前向，`softmax(logits)` 得每 token 16 维概率（训练评估用 CUDA bf16 autocast，权重 fp32）。
3. **投影到字符**。对每个 token 的 `(start,end)` 字符偏移，把该 token 的概率向量累加到 `[start:end)` 每个字符上并计数（跳过 `start==end` 的特殊 token）；重叠区取算术平均；没被任何窗口覆盖的字符强制 `P(O)=1`（:101-105）。**偏移是 Python Unicode 码点下标**，不是 UTF-16——iOS 端需要转换。
4. **阈值**。`spans_from()`（spans.py:11-42）：字符 `active = P(O) < threshold`（threshold=0.5，`threshold.json` 的 dev F1=0.9492，P=0.945/R=0.953）；类别取非 O 概率的 argmax。
5. **补空格与跨度合并**（spans.py:15-27）：两个 active 字符之间恰有 1 个空格/Tab 时补进跨度并继承前一类别；再按行（`\n` 截断）切 run，去掉首尾空白，类别用 run 内字符的多数票（`np.bincount.argmax`，:39）。输出 `{start,end,text,label}`，左闭右开。
6. **注意**：没有 BIO、没有 CRF/Viterbi，纯 per-token softmax；跨度不跨行；"同一值多处出现"的一致性补标只在训练数据合成时做（README.md:62），推理时没有。

dmax `train_log.json` 记录的训练参数：xlm-roberta-large、5 epoch、lr 1.5e-5、batch 16、dev 8%、seed 13、训练 800+1200 份合成文档；训练日志约 924 秒（A40）。

## 4. "+OPF" PII 层

- **OPF = OpenAI Privacy Filter**（`openai/privacy-filter`，baselines/models.json 固定 revision `7ffa9a043d54d1be65afb281eddf0ffbe629385b`，源码 revision `f7f00ca7...`）。
- 来自 baselines/README.md 的信息：8 类 PII 展开为 BIOES 标签，Viterbi 解码（`viterbi_calibration.json`），源码与权重均 Apache 2.0，模型卡强调主要面向英文；使用 tiktoken 分词，推理依赖 torch + tiktoken + safetensors。
- **参数量、层数、是否支持长上下文：repo 内没有记载**，本次也未下载权重（dmax 上 `/root/privacy-codec/models` 只有 xlm-roberta-large、mdeberta、qwen），需要时需另行从 HF 获取并核对。
- 运行方式：`baselines/adapters.py:196-208`，`OPF(model=<dir>/original, device=...).redact(text).detected_spans` 逐文档整篇送入（`chunking: none`）；在 Mac(CPU, 4 线程)上 62 份文档推理 57.7 秒（`baselines/results/opf.run.json`）。
- 完整系统 = 金融模型跨度 ∪ OPF 跨度（README.md:69），代码中无单独的融合脚本，评分时在 `training/score.py --with-pii opf` 里取并集。冲突/重叠没有做类别仲裁。

## 5. 复敏（restoration）

### 5.1 已提交仓库
没有。`repo/` 只有检测，没有占位符、映射或还原逻辑。

### 5.2 dmax 上未入库的在研代码 `/root/privacy-codec/restoration/`（mtime 2026-12-01，仍在变动，仅作参考）
- `codecs.py`：`mask(doc_id, text, spans, scheme)` 返回 `(masked_text, mapping)`；`merge()` 先把重叠跨度并集，类别取最长成员（:~50）。
  - **占位符格式 `[TAG_n]`**（方括号 + 英文大写类 + 序号），如 `[AMOUNT_1]`、`[NAME_2]`。TAG 映射表 `TAGS`：15 个 fin_* 各一个（ACCOUNT/SECRET/REF/DATE/AMOUNT/PARTY/DETAIL/BALANCE/INCOME/TAX/CREDIT/TERMS/HOLDING/INSURANCE/PROFILE），外加 8 类 PII（NAME/EMAIL/PHONE/ADDRESS/URL/DATE/ID/SECRET）。
  - **一致性**：按"原文字符串"去重（`by_value`），同一值在全文同一占位符，计数器按 TAG 分别递增；`mapping=[{token, original, tag, kind}]`。不跨文档共享。
  - **surrogate 方案**（保真替换）：金额按 0.55–1.6 倍随机缩放并保持格式，日期平移 20–300 天，数字串逐位随机，人名/机构用假名表；用 `sha256(doc_id|original)` 做种子，保证同一值同一假值；失败回退占位符。
- 还原：`restore_exact`（逐 token 字符串替换，长的先换）与 `restore_lenient`（容忍去括号/大小写/下划线变化，surrogate 数字按值回映）。
- **"program" 方案**（`runtime.py` + `run.py`）：让远端 LLM 只看占位符并返回一段 Python `solve(V, local)`，由**本机**沙箱执行（`python -I`，30s 超时，空环境变量）去真实值上做算术/比较/格式化；`local()` 可回调本机小模型回答需要隐藏内容的判断。这是针对"远端要在隐藏值上做计算"的方案。
- 评测：`tasks.py` 用 gpt-5.5 为每份 v0.2 文档生成 lookup/transform/compute/compare/generate 五类任务；`run.py` 的 8 个条件（original ×2、placeholder/surrogate/program × gold/system）；`score.py` 对比远端在原文上的答案。已有 `gpt-5.4-mini` 的 8 个 run 文件，但**没有汇总结果可读**（`scores-*.json` 未找到），我没有汇总数字，结论暂缺。
- 与 ANet Hi 的对应：占位符 `[AMOUNT_1]` 与现有 Privacy.swift 的 `⟦PHONE_1⟧` 思路一致；其"program"方案是本项目没有的新思路（复敏时的**计算类问题**）。

## 6. 评测结果与已知弱点

数据：`baselines/results/summary-v0.2.md`，README.md:19-31，字符级 P/R/F1(%)。

| 方法 | PII F1 | 金融 P/R/F1 | 整体 F1 | 对照误遮字符 |
|---|---|---|---|---|
| 本文金融模型 | 29.5 (P28.2/R31.0) | 73.5/69.9/**71.7** | 61.1 (R49.2) | 80 |
| 金融模型 + OPF | 59.1 (R75.7) | 55.7/73.2/63.3 | **77.8** (P85.0/R71.7) | 261 |
| OPF 单独 | 76.1 (P96.8/R62.7) | 28.7/15.1/19.8 | 48.7 | 188 |
| 最佳基线 Fastino | 75.2 | 30.6/32.0/31.3 | 60.6 | 1,867 |

迭代：mDeBERTa-base 800 文档 68.6 → XLM-R-large 800 文档 70.4 → XLM-R-large 2000 文档 71.7（README.md:73-79）。mDeBERTa 与 XLM-R 概率平均集成无提升（70.6）。

按类别金融 F1（`docs/results-v0.2.json`）：账单/对账单 79.8、支付争议 81.4、**中文 85.8**、税表 65.6、发票 78.2、租约 62.5、法律合同 53.8、**医疗问诊 24.1、邮件页脚 14.9**。

已知弱点：
- **单独不能当 PII 检测器**：PII 范围 R 只有 31%，必须叠加 OPF/规则；叠加后 PII 召回 75.7%，但 PII 精确率降到 48.4%（金融模型遮的金额在 PII 范围算误遮，这是评分口径，不完全是缺陷）。
- 金融 F1 71.7% 是在 47 份文档上测的，其中中文只有 9 份；合成验证集 F1≈95%，明显高于真实基准，说明合成分布与真实分布仍有差距（README.md:96）。
- 合同、问诊表、邮件弱。
- 标注由 gpt-5.4-mini 生成候选，再由 gpt-5.5 复审，**没有人工复核导出**（CONTEXT.md:23, 102-105）。
- OPF 主要面向英文，中文 PII 召回未单独评测；基线表中 OPF 中文金融召回 19.2%、英文 14.7%（summary-v0.2.md "按语言"）。
- 中英文训练覆盖：synth-1/2 共 2000 份，含汉字的文档 138+122=260 份（约 13%），平均 5.4–5.6k 字符；测试中文占 9/47（19%）。**训练里中文占比偏低**。手机端典型输入（短消息、语音转写、聊天记录）与训练分布（长账单/税表/合同，平均 5.5k 字符）差异很大，是主要风险。
- 标签分布极不均衡：`fin_auth_secret` 仅 169 条、`fin_insurance_claim` 630、`fin_credit_risk` 1,674，而日期/金额/税务各 1.5–1.9 万。稀有类召回需单独验证。

## 7. 许可

- **基座模型**：`xlm-roberta-large`（FacebookAI），MIT；mDeBERTa-v3-base MIT（baselines/README.md 未逐一写明，此条为我的常识判断，**需上线前在 HF 模型卡复核**）。
- **本项目 checkpoint**：repo **没有 LICENSE 文件**，README.md:170 说权重不入库；仓库是团队私有，权重与代码的对外授权需团队自行决定。
- **训练数据**：2,000 份文档由 `gpt-5.5`（经 Gravitex 网关）生成，受生成服务条款约束，repo 未声明可否用于商业训练，需团队确认。上游 pdf-pii-bench：CC BY 4.0，IRS 模板为美国政府公共领域（data/upstream/data/LICENSE）；benchmark 只用于测试，不参与训练。
- **OPF**：Apache 2.0（baselines/README.md）。Piiranha 为 CC BY-NC-ND（不可用），NVIDIA GLiNER-PII 为 NVIDIA Open Model License，Fastino/GLiNER multilingual Apache 2.0，Qwen3 Apache 2.0。
- **密钥**：`gravitex_token` 被 .gitignore 排除，common.py:`api_key()` 读取，我们不需要它，不要复制。

## 8. 可复用的接口与脚本

| 资产 | 位置 | 用途 |
|---|---|---|
| 标签表 | `training/spans.py:4-7`、`data/taxonomy.json` | iOS 端 label 枚举与说明文案 |
| 字符概率→跨度解码 | `training/spans.py:11-42`（纯 numpy） | **直接移植到 Swift**（约 40 行） |
| 窗口平均逻辑 | `training/train.py:81-106` | Swift/CoreML 推理参考 |
| 阈值 | dmax `ckpt-*/threshold.json` | 0.5 |
| 占位符/surrogate/还原 | dmax `restoration/codecs.py`（未入库） | 复敏设计参考，需让团队先提交 |
| 本机沙箱执行 | dmax `restoration/runtime.py` | "远端出程序、本机执行"思路 |
| OPF adapter | `baselines/adapters.py:196-208` | 若自带 PII 层，如何调用 |
| 字符级评分器 | `training/score.py`、`benchmarks/*.zip` 的 `score.py`（纯标准库） | 我们的回归测试 |
| 合成数据生成器 | `training/synthesize.py` | 补手机场景数据 |
| 评测数据 | `benchmarks/finance-positive-v0.2.zip`(`inputs.json`) | 端侧精度对齐测试集 |
| 模型输入/输出 | HF `AutoModelForTokenClassification` | 输入 `input_ids`、`attention_mask`，输出 `[B,T,16]` logits |

没有 HTTP 服务/CLI 打包接口：推理只能通过 `training/train.py predict --data X.json --model DIR --output Y.json`，且写死 `torch.device("cuda")`（train.py:169），CPU/Mac 上要改。

## 9. ANet Hi 需要什么，缺口在哪

**需要**
1. **端侧模型**：xlm-r-large fp32 2.2GB，iPhone 13 Pro Max（A15，6GB）不现实。需要 CoreML 转换 + 量化（int8/4-bit palettize，约 0.5–0.6GB 权重；其中词嵌入 250002×1024 约 1GB fp32，是最大块，可做词表裁剪 + 量化），或蒸馏到 base/small 规模。这是本组工作的下一步（见 /root/anethi-coreml 的任务）。
2. **在 tokenizer 层面**：Swift 端需要 sentencepiece(Unigram) 的 offset 映射实现（或预编译 tokenizer.json 的 swift-transformers 路径），并把 UTF-16 与 Unicode 码点偏移互转。
3. **PII 层**：8 类 PII 要么用 OPF（体积/中文能力未知，需评估），要么保留 Privacy.swift 正则 + 本模型；建议**正则（确定性：手机/邮箱/卡号 Luhn/身份证）在前，金融模型在后，取并集**，跨度合并时 PII 类优先。
4. **复敏**：沿用 `[TAG_n]`/⟦⟧ 占位符 + 本机 mapping，按值去重保证一致；mapping 只存在手机；对计算类问题考虑 "远端出程序、本机执行" 的方案（但 iOS 无 Python，需换成受限表达式/JS 沙箱）。
5. **用户开关**：敏感类（finance/health/identity）脱敏后可发，默认开、可关；taxonomy 需要映射到 §3 数据分级 P0/P1/P2（建议 auth_secret/payment_account/kyc → P0 即使脱敏也不发，由用户决定；其余 → P1）。这是产品映射建议，不是 repo 的内容。

**缺口**
- 无 health、identity（身份证/护照）、通用聊天场景类别：本模型不覆盖健康；医疗问诊类 F1 仅 24%。
- 训练数据偏长文档、偏英文，短消息/聊天/语音转写没有验证。
- 无端侧实现、无 CoreML/ONNX 导出脚本、`predict` 写死 CUDA。
- 无复敏已入库代码、无复敏结果数字；`restoration/` 仍在 dmax 变动，建议请团队提交后再依赖。
- 模型与训练数据的商业授权未声明（gpt-5.5 合成数据、基座模型授权需复核）。
- OPF 体积与中文能力 repo 未记载。
- 检测无"置信度/漏检兜底"机制：召回 69.9%（金融）意味着约三成金融值会原样发出，必须在 UI/文档里明确，且保留"整条消息不发送"的开关。
