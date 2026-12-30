# MoonBit 开源大赛黑客松申报说明 — `moonbit-pyemd` (`xyx070505/pyemd@0.2.1`)

---

## 1. 项目名称

**`moonbit-pyemd` — 纯 MoonBit 经验模态分解（EMD / EEMD / CEEMDAN）与希尔伯特-黄变换（HHT）自适应非平稳信号分析库**

- **目标模块名**：`xyx070505/pyemd`（版本 `0.2.1`，已实时发布于 `mooncakes.io`）
- **上游参考与算法对齐**：[`laszukdawid/PyEMD`](https://github.com/laszukdawid/PyEMD)（Python `EMD-signal`，Apache-2.0 许可）
- **首选目标后端**：`wasm-gc`（全量同步支持 `js`、`wasm-gc`、`native` 三后端）

---

## 2. 项目简介

`moonbit-pyemd` 是面向非线性、非平稳时间序列分析的 Clean-Room 纯 MoonBit 1.0 科学计算核心库，忠实移植自 Python 经典库 `laszukdawid/PyEMD`（Apache-2.0）的核心算法栈并完成工程化增强。库内零第三方运行时依赖（仅依赖 `moonbitlang/core`）、零 C FFI，要求 `moonc >= 1.0.0-rc3`（已于官方 `moonc v1.0.0-rc3+59b6157b9` 实测全绿）并在全部三后端（`js`、`wasm-gc`、`native`）通过 debug 与 `--release` 双模式 `--deny-warn` 全量编译与测试，全仓非测试 `.mbt` 代码保持 0 `unwrap()` / 0 `panic()` / 0 `abort()` / 0 吞错。

核心交付物涵盖：
1. **极值检测与 Rilling 镜像边界延拓**（`extrema.mbt`）：支持平台极值中点处理、过零点统计、3 点抛物线亚采样顶点细化（`parabol`）以及 `Mirror` / `Symmetric` / `Clamped` 三种边界延拓，抑制样条端点发散；
2. **四类纯 MoonBit 包络样条内核**（`spline.mbt`）：$O(n)$ 三对角 **Not-a-Knot 三次样条**、**Natural 自然三次样条**、**Akima 1D $C^1$ 样条**（抑制冲击过冲）与 **PiecewiseLinear 分段线性插值**，相对 `scipy.interpolate` 最大误差 `<= 1.78e-15`；
3. **三大自适应分解算法**（`emd.mbt`、`eemd.mbt`、`prng.mbt`）：标准 `emd`（支持 PyEMD Cauchy/SD+缩放方差、Rilling `(theta1, theta2, alpha)`、Huang S-number 与固定迭代 `fixe` 四种筛选停止准则）、确定性种子 `eemd`（SplitMix64 + Box-Muller 高斯白噪声）与 Torres (2011) `ceemdan`，全部满足机器精度级可加重构（`<= 4.44e-16`）；
4. **任意长度离散希尔伯特变换、包络解调与希尔伯特-黄变换（HHT）**（`hilbert.mbt`）：内置 Radix-2 + **Bluestein Chirp-Z FFT**（对素数/奇数/合数长度均达 $O(N \log N)$），计算复解析信号（相对 `scipy.signal.hilbert` 最大误差 `8.68e-14`）、瞬时幅值、相位解缠绕（含非有限值防死循环保护）、瞬时频率（`2.26e-12` Hz）、单边包络解调谱 `envelope_spectrum`（相对 SciPy/NumPy 误差 `7.18e-13`）、支持非均匀采样梯形积分的边际希尔伯特谱 $h(f)$ 与二维时频能量矩阵 $H(f, t)$；
5. **Fail-Closed 工程外围与离线可视化**（`parser.mbt`、`audit.mbt`、`render.mbt`、`js/api.mbt`、`tools/pyemd.cjs`）：纯 MoonBit 字节解码器 `parse_timeseries_bytes`（同时支持 UTF-8 无/含 BOM 与 Windows 工程工具常见的 **UTF-16 LE/BE BOM**，严格拒绝非法字节与孤立代理项）、严格 1-based 行号诊断的 CSV/TSV/JSON 解析器（支持 CRLF/Fortran `D` 指数、`# KEY: VAL` 与 `# KEY = VAL` 语义指令、表头与指令单位冲突检查，以及 `s`/`ms`/`us`/`ns`/`min`/自包含 `sample` 全部 6 种物理时间单位不变性）、含 `AuditThresholds::validate`（防 `NaN` 阈值绕过）的独立守恒与正交性审计证书（`EmdAuditCertificate`）、选择性 IMF 重构原语 `reconstruct_selected`、防 `NaN` 回归快照 `diff` 门禁、零依赖纯 MoonBit SVG（IMF 叠图 + HHT Viridis 热力图）与离线 HTML5 报告生成器，以及经 **34 项**子进程契约测试验证的 Node.js CLI。

---

## 3. 项目方向、通用性与生态复用价值说明

### 3.1 方向定位、跨行业通用抽象与多运行时复用价值

本项目属于 **科学计算 / 非平稳时间序列分析基础算法库** 方向。与传统傅里叶变换（STFT/Welch）或小波变换（DWT/CWT）依赖预设正交基不同，经验模态分解（EMD/EEMD/CEEMDAN）结合希尔伯特-黄变换（HHT）完全由数据自适应驱动，通过局部特征时间尺度将任意非线性非平稳 1D 信号分解为若干本征模态函数（IMF）与单调残差，广泛服务于生物医学信号（ECG/EEG）、旋转机械故障诊断（轴承/齿轮箱振动）、地球物理地震波、音频声学调制解调与金融/气候趋势分离。

为避免“单一细分场景工具”局限，本库将底层数学与工程能力拆解为 **4 组可被下游 MoonBit 应用独立组合复用的通用原语**，并面向三类主流部署形态提供开箱即用的零依赖支持：
1. **可复用通用数值原语**：`fit_cubic_spline`（Not-a-Knot / Natural / Akima 1D / Linear 通用插值）、`fft_complex`/`ifft_complex`/`hilbert_analytic`/`envelope_spectrum`（任意长度 Bluestein Chirp-Z FFT、解析信号与包络解调）、`emd`/`eemd`/`ceemdan` + `reconstruct_selected`（自适应分解、去趋势与无相移频带重构）、`parse_timeseries_bytes` + `audit`/`diff_results`/`render_*`（UTF-8/UTF-16 BOM 严格字节解析、守恒审计与离线可视化）；
2. **三类下游生态部署形态**：① **浏览器 Wasm-GC 零后端在线波形分析与离线报告**（单文件编译至 Wasm-GC，无服务器依赖）；② **边缘/服务端 Native 高性能实时监测与故障诊断流水线**（Native Release 耗时 `36–69 ms`，较 JS 提速 `3.4–4.5×`）；③ **CI 自动化数值回归门禁与外部 MoonBit 包组合**（通过 `examples/public_consumer` 及 `audit`/`diff` 确定性退出码 `0/2/3` 接入研发管线）。

库内采用领域无关的 `TimeSeries`、`EmdConfig`、`EemdConfig`、`CeemdanConfig`、`DecomposeResult`、`HilbertSpectrum`、`EmdAuditCertificate` 与 `DiffReport` 通用抽象，同时内置 8 类确定性工程基准信号（`two_tone`、`chirp_combo`、`ecg_wander`、`bearing_fault`、`mode_mixing`、`pure_cosine`、`monotonic_trend`、`seismic_packet`）与 4 个标准 CSV 算例文件（`examples/chirp_combo.csv`、`examples/ecg_wander.csv`、`examples/bearing_fault.csv`、`examples/two_tone_ms.csv`）。

### 3.2 带日期的生态查重结论（Gate 1 检索回执）

- **检索日期**：`2026-12-28`
- **检索范围**：`mooncakes.io` 全量索引 **4,936** 个包 + GitHub 实时 `language:MoonBit` 仓库检索
- **概念与同义词集合**：`hilbert-huang, empirical-mode, ceemdan, eemd, imf, sifting, instantaneous-frequency, analytic signal`
- **检索结果**：在 `mooncakes.io` 中检索到 **0** 个经验模态分解 / 希尔伯特-黄变换相关包（关键词 `imf` 仅命中影视后期 SMPTE IMF 工具 `MaoDingA/moonpost`，与本征模态函数无关），在 GitHub `language:MoonBit` 中检索到 **0** 个相关包。

### 3.3 相邻生态包对比与协作衔接说明

MoonBit 现有信号处理与数学生态中存在若干**相邻但不重叠**的优秀包，下表明确区分彼此职责与实际生态协作路径：

| 相邻 Mooncakes 包 | 核心能力定位 | 与 `moonbit-pyemd` 的核心差异 | 实际生态衔接场景 |
|---|---|---|---|
| `moonbitstack/moondsp` 与 `2227057182/moonbit-dsp@0.1.0` | 线性平稳 DSP：FIR/IIR 数字滤波、固定窗 FFT/STFT、基础信号算子 | 仅提供固定参数线性滤波与平稳频域变换；不包含数据自适应 IMF 筛选（EMD/EEMD/CEEMDAN）及非平稳瞬时频率解析 | 在工业振动或 ECG 流水线中，先由 `moonbit-pyemd` 自适应分离基线漂移与高频冲击模态，再交由 `moondsp` 对选定 IMF 执行抗混叠 FIR/IIR 后处理 |
| `PaperY0/wavelets@0.1.0` | 固定母小波基的 PyWavelets DWT/CWT 小波分解与重构 | 依赖预先选定的固定小波基（Haar/Daubechies 等），存在基函数选择与海森堡时频测不准折中；`moonbit-pyemd` 则是无预设基、完全数据驱动的非线性分解 | 在非平稳故障诊断中，对比小波多分辨子带能量与 `moonbit-pyemd` 的希尔伯特边际谱 $h(f)$ 进行双方法交叉验证 |
| `chgttyyr/MoonSpectrum@0.2.2` | 基于 FFT / Welch 周期图的平稳功率谱密度（PSD）估计 | 面向全局平稳信号的平均频谱统计，无法刻画频率随时间连续演化的瞬时频率轨迹 $f_k(t)$ 与时频希尔伯特谱 | 将 `MoonSpectrum` 的平稳 Welch PSD 与 `moonbit-pyemd` 输出的边际希尔伯特谱 $h(f)$ 对照，量化非平稳调频信号中的能量时变分布 |
| `fantastic357/moons2` | Google S2 球面几何索引的 64 位 Hilbert 空间填充曲线 | 虽名称含 “Hilbert”，但属于离散球面几何空间填充曲线，与信号处理中的希尔伯特解析变换（Hilbert Transform）完全无关 | 无功能重叠（仅作概念消歧说明） |

---

## 4. 预期使用场景（3 个可复现端到端真实案例）

### 场景 1：Web/Wasm-GC 离线报告与非平稳线性调频信号（Chirp）瞬时频率追踪
- **目标角色与解决的问题**：面向前端/桌面科研工具与结构动力学监测团队，在无 Python/服务器依赖下解析频率随时间连续漂移的调频分量与多项式趋势，避免传统 FFT 频谱涂抹并一键导出自包含离线报告。
- **输入数据**：`examples/chirp_combo.csv`（512 点，256 Hz，包含 4 → 20 Hz 线性调频 + 1.5 Hz 低频载体 + 二次漂移趋势）。
- **复现命令**：
  ```bash
  moon run cmd/main --target js
  moon run cmd/render_report --target wasm-gc > chirp_report.html
  node tools/pyemd.cjs hht examples/chirp_combo.csv --freq-bins 64 --time-bins 32
  node tools/pyemd.cjs render-html examples/chirp_combo.csv --out chirp_report.html --exclusive
  ```
- **实测可复现输出**：精准分离出 **2 个 IMF + 单调二次残差**；IMF 0 追踪 4 → 20 Hz 调频分量（能量加权平均瞬时频率 `12.27 Hz`，后半段瞬时频率显著高于前半段），IMF 1 恢复低频载体（平均瞬时频率 `1.495 Hz`，误差 `< 0.35%`）；最大可加重构误差 **`4.44e-16`**，正交性指标 **`IO = 0.0224`**，审计证书 `certified = true`，并生成含内联 SVG 的零外链离线 HTML5 报告。

### 场景 2：可穿戴/嵌入式生物医学心电（ECG）CEEMDAN 漂移分离与选择性重构
- **目标角色与解决的问题**：面向可穿戴医疗与生物医学信号流水线，在 Wasm-GC / Native 端无相移分离 `0.35 Hz` 呼吸基线漂移与 `50 Hz` 工频干扰，避免传统高通滤波器导致 ST 段相位畸变。
- **输入数据**：`examples/ecg_wander.csv`（512 点，256 Hz，72 BPM 合成 P-QRS-T 复合波 + 0.35 Hz 呼吸漂移 + 50 Hz 干扰）。
- **复现命令**：
  ```bash
  moon run cmd/ecg_wander --target wasm-gc
  node tools/pyemd.cjs ceemdan examples/ecg_wander.csv --trials 16 --epsilon 0.015 --max-imf 6
  ```
- **实测可复现输出**：16 次确定性自适应噪声集成将心电信号稳定分解为 **6 个 IMF + 低频漂移残差**，通过 `@pyemd.reconstruct_selected` 保留生理频带（0.7–40 Hz）IMF，去除 `71.22` 单位漂移/干扰能量并保留 `22.77` 单位心脏复合波能量；最大重构误差 **`2.22e-16`**，审计 `certified = true`，相同种子多次运行 SHA-256 摘要完全一致。

### 场景 3：工业预测维护 Native 流水线（轴承故障 EEMD + 包络解调）与 CI 回归门禁
- **目标角色与解决的问题**：面向旋转机械故障诊断工程师与自动化 CI 测试管线，在 Native 端利用 EEMD 消除模态混叠并直接调用 `@pyemd.envelope_spectrum` 检出早期轴承内圈周期冲击频率，同时通过 `audit`/`diff` 与 `examples/public_consumer` 建立跨平台回归门禁。
- **输入数据**：`examples/bearing_fault.csv`（512 点，256 Hz，12 Hz 周期冲击调制 95 Hz 阻尼共振 + 3 Hz/6 Hz 轴频谐波 + 高斯噪声）及 `examples/two_tone_ms.csv`。
- **复现命令**：
  ```bash
  moon run cmd/bearing_fault --target native
  node tools/pyemd.cjs render-svg examples/bearing_fault.csv --kind imf --out bearing_imfs.svg --exclusive
  node tools/pyemd.cjs audit examples/two_tone_ms.csv --max-io 0.25
  ```
- **实测可复现输出**：16 次确定性 EEMD 提取高频共振模态 IMF 0（载频 `91.48 Hz`），经 `@pyemd.envelope_spectrum` 解调精确检出故障特征频率 **`12.0 Hz`**（与注入故障频率 `12.0 Hz` 误差 `0.0 Hz`），最大重构误差 **`<= 4.44e-16`**（JS/Wasm-GC `2.22e-16`，Native `4.44e-16`），三后端（`js`/`wasm-gc`/`native`）结果一致。

---

## 5. 拟实现的核心功能与验证边界

### 5.1 核心规范内能力（In-Spec Core Scope，已全部实现并验证）

| 模块文件 | 公开 API / 能力 | 验证结果与实测精度 |
|---|---|---|
| `types.mbt` | `PyEmdError`、`SplineKind`、`ExtremaBoundary`、`EmdConfig`（`default`/`rilling`/`with_s_number`/`validate`）、`EemdConfig`、`CeemdanConfig`、`TimeSeries`、`DecomposeResult`、`HilbertSpectrum`、`AuditThresholds`（含 `validate`）、`EmdAuditCertificate`、`DiffReport` | 全部结构导出于冻结接口 `pkg.generated.mbti`，严格参数校验 Fail-Closed（拒绝互斥停止准则与 `NaN`/负审计阈值） |
| `extrema.mbt` | `find_extrema`（含平台极值中点与过零点）、`extract_extrema_points`（`simple`/`parabol` 抛物线顶点）、`prepare_envelope_points`（`Mirror`/`Symmetric`/`Clamped`） | 3 点抛物线顶点误差 `< 1e-12`；三种边界延拓保证严格单调节点覆盖全时域 |
| `spline.mbt` | `fit_cubic_spline`、`CubicSpline::eval`、`CubicSpline::eval_array`（`NotAKnot`、`Natural`、`Akima`、`PiecewiseLinear`） | 对照 `scipy.interpolate` 最大误差：`NotAKnot` **`6.11e-16`**、`Natural` **`4.44e-16`**、`Akima` **`5.00e-16`**、`Linear` **`0.00e+00`** |
| `prng.mbt` | `SplitMix64`（`next_u64`/`next_uniform_open`/`next_gaussian`/`gaussian_array`）、`sha256_hex`、`sha256_decompose_result` | 通过 NIST FIPS 180-4 SHA-256 官方向量（`""` 与 `"abc"`）校验；跨运行时确定性噪声 |
| `emd.mbt`、`eemd.mbt` | `emd`、`eemd`、`ceemdan` | 支持 Cauchy/SD、Rilling、S-number、`fixe`；独立 NumPy 验证重构误差 **`<= 4.44e-16`**、能量恒等式残差 **`<= 7.42e-16`**、正幅值缩放不变性；上游 `EMD-signal` 相关性 `1.000000` / `0.999678` / `0.999994` |
| `hilbert.mbt` | `fft_complex`、`ifft_complex`（Radix-2 + Bluestein Chirp-Z）、`hilbert_analytic`、`unwrap_phase`、`instantaneous_frequency`、`envelope_spectrum`、`hilbert_huang_transform` | 覆盖 7 种长度（含素数 `127/251/313`），对照 `scipy.signal.hilbert` 解析误差 **`8.68e-14`**、瞬时幅值 **`8.70e-14`**、瞬时频率 **`2.26e-12` Hz**、包络解调谱 **`7.18e-13`**；支持非均匀时间网格精确梯形边际谱积分 |
| `parser.mbt`、`signals.mbt` | `decode_timeseries_bytes`、`parse_timeseries_bytes`、`parse_timeseries`、`parse_timeseries_json`、`format_timeseries_csv`、`parse_decompose_snapshot_json`、`time_unit_scale_seconds`、`available_signals`、`generate_signal` | 纯 MoonBit 支持 UTF-8（无/含 BOM）、**UTF-16 LE/BE BOM**、CRLF/TSV/Fortran `D` 指数；全部 6 种时间单位（`s`/`ms`/`us`/`ns`/`min`/自包含 `sample`）与 UTF-16 BOM 不变性最大漂移 **`5.00e-15`**；对未知 `# KEY: VAL`/`# KEY = VAL` 指令、表头单位冲突、畸形 UTF-8/UTF-16、`NaN`/`Inf`/`U+FFFD` 返回 1-based 行号错误 |
| `audit.mbt` | `audit`、`reconstruct_selected`、`diff_results` | 独立校验可加重构、能量守恒恒等式、Huang 正交性指标（IO）、逐 IMF 极值/过零一致性、残差单调性与 SHA-256 指纹；防 `NaN` 阈值/数据绕过；`reconstruct_selected` 支持选择性 IMF/残差重构并拒绝越界或重复索引 |
| `render.mbt` | `render_decomposition_svg`、`render_hilbert_svg`、`render_html_report` | 纯 MoonBit 零外部依赖输出，完整 XML 转义，离线 HTML5 零外链 |
| `js/api.mbt`、`tools/pyemd.cjs` | Node CJS 绑定与完整 CLI（`signals`/`emd`/`eemd`/`ceemdan`/`hht`/`audit`/`diff`/`render-svg`/`render-html`） | 支持 `--stdin`/`-`、UTF-16 LE/BE BOM 严格解码、全子命令参数透传、`--out --exclusive` 原子写入与确定性退出码 `0`/`2`/`3`；`tools/ci-consumers.py` **34 / 34** 子进程契约测试全通过 |
| `cmd/*`、`examples/public_consumer` | 4 个可运行演示程序（`cmd/main`、`cmd/ecg_wander`、`cmd/bearing_fault`、`cmd/render_report`）及独立外部消费包 `examples/public_consumer` | 三后端（`js`/`wasm-gc`/`native`）全量构建、运行与跨后端数值一致性验证通过（`tools/ci-public-consumer.py`） |

### 5.2 自动化验证矩阵汇总

- **MoonBit 单元测试与可执行文档测试**：共 **42 个测试**（36 个核心/边界/多编码/不变性测试 + 6 个 `README.mbt.md` `mbt check` 文档测试），在 `moonc >= 1.0.0-rc3` 的 `js`、`wasm-gc`、`native` 三后端 debug 与 `--release` 双模式均 **42/42 通过**且 `--deny-warn` 零告警；
- **三后端 Release 性能实测（`tools/bench_perf.py`，5 次中位数）**：`cmd/main`（512 点调频 EMD+HHT+审计）`js=123.37 ms` / `wasm-gc=51.77 ms` / `native=36.10 ms`（Native 较 JS 提速 3.42×）；`cmd/bearing_fault`（512 点 16 试次 EEMD+包络解调）`js=310.93 ms` / `wasm-gc=107.14 ms` / `native=69.04 ms`（Native 较 JS 提速 4.50×）；
- **独立数值 Oracle 校验**：`verification/verify_oracle.py`（Python 3.13 + NumPy 2.5 + SciPy 1.18，涵盖样条、任意长度 Hilbert、包络解调谱、6 种时间单位与 UTF-16 LE/BE BOM 不变性、独立 NumPy 重构与三后端一致）全项通过；`verification/verify_pyemd.py` 在 `.github/workflows/ci.yml` 中安装上游 `EMD-signal` 后执行 `--strict` 直接交叉比对；
- **包归档与对抗变异门禁**：根目录 `.moonignore` 排除 `verification/`，`tools/ci-package.py` + `tools/verify-package.py` 校验 `moon package --list` 真实归档（含 OSI Apache-2.0 `LICENSE` SHA-256、`NOTICE` 上游归属与 `SOURCES.md`，且禁止 `verification/` 泄漏），并拒绝全部 **10 个对抗变异包**。

### 5.3 规范外非目标边界（Out-of-Spec Non-Goals）

为保持核心 1D 时间序列分解库边界清晰，以下属于 1D PyEMD 核心规范之外的扩展能力明确列为非目标（Out-of-Spec Non-Goals），不与上文核心 1D 能力承诺冲突：
- 二维图像经验模态分解（2D BEMD / Image EMD）与多通道复数/多变量经验模态分解（MEMD / Bivariate EMD）；
- GPU / CUDA / 多线程并行集成加速与实时音频硬件流采集；
- 交互式桌面 GUI 绘图编辑器或云端仪表盘服务。

---

## 6. 项目原创性说明

本项目全部 MoonBit 源代码（`types.mbt`、`prng.mbt`、`extrema.mbt`、`spline.mbt`、`emd.mbt`、`eemd.mbt`、`hilbert.mbt`、`parser.mbt`、`signals.mbt`、`audit.mbt`、`render.mbt`、`js/api.mbt`、`cmd/*`、`examples/public_consumer/*` 及全部测试与 CLI/CI 脚本）均为 Clean-Room 独立原创实现，未拷贝任何上游 Python/C 源码。

在忠实对齐 `laszukdawid/PyEMD` 与 Huang (1998) / Rilling (2003) / Wu & Huang (2009) / Torres (2011) 数学规范的基础上，本项目的独立工程创新包括：
1. 纯 MoonBit 三对角斜率型 Not-a-Knot 样条与 Akima 1D 样条统一内核；
2. 纯 MoonBit Radix-2 + Bluestein Chirp-Z 任意长度 FFT 与 Marple 离散希尔伯特解析变换；
3. 跨 JS / Wasm-GC / Native 确定性 SplitMix64 + Box-Muller 噪声引擎，使 EEMD/CEEMDAN 可在 CI 中进行确定性回归审计；
4. 具备物理时间单位不变性（`s`/`ms`/`us`/`ns`/`min`/`sample`）的 Fail-Closed 解析器、独立守恒审计证书（`EmdAuditCertificate`）、快照回归 `diff` 门禁与纯 MoonBit 离线 SVG/HTML5 可视化报告生成器。

---

## 7. 依赖与参考项目说明

- **运行时依赖**：仅依赖 MoonBit 官方标准库 `moonbitlang/core`（`math`、`string`、`json`），**零第三方运行时包依赖、零 C FFI**。
- **规范与测试数据三级溯源**（完整清单见 `SOURCES.md` 与 `NOTICE`）：
  1. **第一级（原创合成）**：全部 8 个信号生成器（`signals.mbt`）与 4 个样例 CSV（`examples/chirp_combo.csv`、`examples/ecg_wander.csv`、`examples/bearing_fault.csv`、`examples/two_tone_ms.csv`）均由闭式数学公式与确定性 PRNG 生成，按 Apache-2.0 原创发布；
  2. **第二级（公开学术文献与公有标准）**：依据 Huang (1998)、Rilling (2003)、Wu & Huang (2009)、Torres (2011)、Marple (1999)、Akima (1970) 公开数学公式及 NIST FIPS 180-4（公有领域，17 U.S.C. § 105）SHA-256 标准测试向量进行 Clean-Room 实现；
  3. **第三级（上游许可归属与离线对照工具）**：`NOTICE` 完整逐字保留上游 `laszukdawid/PyEMD`（`Copyright 2017 Dawid Laszuk`，`EMD-signal 1.10.16`）的 Apache-2.0 版权、非背书与 `"AS IS"` 免责声明；离线验证脚本 `verification/verify_oracle.py`（Python + NumPy/SciPy）与 `verification/verify_pyemd.py`（`EMD-signal`）通过 `.moonignore` 与 `tools/verify-package.py` 强制排除在发布包之外，仅作为离线测试与 CI 外部对照引擎运行，**未链接、未拷贝、未随 MoonBit 包分发**。
- **本项目许可证**：逐字节安装 OSI 官方 **Apache-2.0** 原文（`LICENSE`，11,358 B，LF，SHA-256 `cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30`），通过 `.gitattributes` 锁定 `LICENSE text eol=lf` 并在 `tools/verify-package.py` 与 `verification/verify_oracle.py` 中强制校验 SHA-256。

---

## 8. GitHub 仓库、Mooncakes 包与提交记录

- **GitHub 仓库 URL**：`https://github.com/xyx070505/moonbit-pyemd`
- **Mooncakes 在线包地址（已实时发布验证）**：[`https://mooncakes.io/docs/xyx070505/pyemd`](https://mooncakes.io/docs/xyx070505/pyemd)（`xyx070505/pyemd@0.2.1`，支持 `moon add xyx070505/pyemd@0.2.1`，已通过 `hackathon_preflight.py --stage pre-acceptance --check-live` 实时 `HTTP 200` 在线校验，**40 PASS / 0 WARN / 0 FAIL**）
- **GitHub Actions 全绿 CI 记录**：[`Run 52773555984`](https://github.com/xyx070505/moonbit-pyemd/actions/runs/52773555984)（`ubuntu-24.04` / `moonc >= 1.0.0-rc3` 全量 19 步全绿，含三后端 42/42 debug 与 `--release` 双模式测试、`.moonignore` 排除 `verification/` + 10/10 变异包拒绝、34/34 CLI 契约、SciPy/NumPy Oracle 含 `envelope_spectrum` 误差 `7.18e-13` 与 6 单位 + UTF-16 LE/BE BOM 不变性，及上游 PyPI `EMD-signal` `--strict` 交叉校验：EMD `1.000000` / EEMD `0.999678` / CEEMDAN `0.999994`）
- **提交记录与 CI 覆盖**：仓库在 `main` 分支包含 **19 个阶段清晰、可追溯的有效 Git 提交**。`.github/workflows/ci.yml` 完整覆盖全量门禁：`moonc >= 1.0.0-rc3` 版本底线检查、`moon fmt --check`、`moon info` `.mbti` 冻结检查、`moon check --target all --deny-warn`、三后端 42 项 debug 与 `--release` 双模式测试（含 6 项 `README.mbt.md` 文档测试）、三后端 release 构建、`moon package`（`.moonignore` 排除 `verification/`）+ 10 变异包门禁、34 项 CLI 契约测试、三后端独立 `examples/public_consumer` 校验、`cmd/*` 实跑、`tools/bench_perf.py` 三后端 Release 基准及 Python NumPy/SciPy + 上游 `EMD-signal` 独立 Oracle 校验。
