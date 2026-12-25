# 第三方材料与分发边界

本仓库按文件来源区分授权。项目原创源码、界面、图标和原创文档采用 [MIT](LICENSE)。下列上游材料保留原条件。请在复制或修改时保留 [NOTICE](NOTICE)、版权、免责声明及适用的原文。仓库发布源码，不提供装有第三方运行环境的应用下载。

## 源码中实际包含的材料

| 位置 | 来源与条件 | 本项目的处理 |
|---|---|---|
| CoreNative/scorer.cpp、CoreNative/weights.h | [Pacidus / py-ssimulacra2 0.3.0](https://pypi.org/project/ssimulacra2/0.3.0/) · BSD-3-Clause | 根据评分逻辑及常量改写，加入原生 RGB 接口、分块计算和 NEON 双精度计算。保留 [Pacidus 原文](core/SSIMULACRA2-LICENSE) |
| 同上 | [JPEG XL 的 SSIMULACRA2](https://github.com/libjxl/libjxl/blob/191cf7e134add38459a460624ddb5fe7a16a176c/tools/ssimulacra2.cc) 与 [Opsin 参数](https://github.com/libjxl/libjxl/blob/191cf7e134add38459a460624ddb5fe7a16a176c/lib/jxl/opsin_params.h) · BSD-3-Clause | 保留 [版权和许可](Licenses/libjxl/LICENSE) 与 [上游专利声明](Licenses/libjxl/PATENTS)。专利声明范围以其原文为准 |
| core/jpeg_transform.py | 自行编写的 ctypes 接口，依据 [libjpeg-turbo 3.0.4 公开 ABI](https://github.com/libjpeg-turbo/libjpeg-turbo/blob/3.0.4/turbojpeg.h) | 没有复制 Python 绑定或 C 库实现。附上 [IJG 原文](Licenses/libjpeg-turbo/README.ijg)、[许可说明及 BSD 原文](Licenses/libjpeg-turbo/LICENSE.md) 和 [Arm SIMD 声明样例](Licenses/libjpeg-turbo/ARM-NEON-NOTICE.txt) |
| App/ui/presets.json | 项目整理的上传限制事实和适用范围，每条保留来源字段 | 原始页面及平台标识的权利归原权利人。缺少正式来源的条目仅供参考 |
| App/ui/logo.svg、App/Artwork.swift | 项目绘制的图标和插图 | SF Symbols 仅通过系统 API 按名称调用，未随仓库提供系统字体、Apple 图标或设计资源包 |

随附的 GNU 协议参考文本来自 [SPDX License List v3.25.0](https://github.com/spdx/license-list-data/tree/v3.25.0/text)。这些文本用于说明下游依赖，与本项目原创代码的 MIT 授权分开。Arm SIMD 声明取自 [上游文件头](https://github.com/libjpeg-turbo/libjpeg-turbo/blob/3a53627306233013dcec61a90f0e9ed302ea5156/simd/arm/aarch64/jccolext-neon.c)。

## 由构建者在本机获取的组件

| 依赖 | 版本与许可线索 | 本机构建保留的资料 |
|---|---|---|
| [CPython](https://docs.python.org/3.12/license.html) | 可重定位的 3.12，PSF 条款及标准库各自的声明 | runtime/Python-LICENSE.txt。解释器供应方可能另含静态依赖 |
| [Pillow](https://pypi.org/project/pillow/13.0.0/) | 13.0.0，MIT-CMU。wheel 内含其他库 | wheel 的 licenses、METADATA、WHEEL、sboms。保留上游 CycloneDX 清单 |
| [pyjpegli](https://pypi.org/project/pyjpegli/0.3.2/) | 0.3.2，BSD-3-Clause | licenses 中的 JPEGli、Highway、libjpeg-turbo 等上游声明 |
| [libjpeg-turbo](https://github.com/libjpeg-turbo/libjpeg-turbo/releases/tag/3.0.4) | 3.0.4，IJG、BSD-3-Clause 与 SIMD 对应的 zlib 条件 | 本机只抽取 arm64 架构并临时签名，许可与致谢见上文 |
| [pillow-heif](https://pypi.org/project/pillow-heif/1.9.0/) | 1.9.0，源码 BSD-3-Clause，固定 macOS wheel 的 LICENSES_bundled.txt 标注 GPLv2 | runtime/Licenses/pillow_heif-1.9.0/licenses，含 LICENSE.txt 和 LICENSES_bundled.txt |
| HEIC wheel 的原生依赖 | [libheif 1.23.7](https://github.com/strukturag/libheif/tree/v1.23.7) 和 [libde265 1.1.3](https://github.com/strukturag/libde265/tree/v1.1.3) 标注 LGPLv3，[x265 4.3](https://github.com/Multicorewareinc/x265/tree/4.3) 标注 GPLv2 | [GPLv2 原文](Licenses/GPL-2.0-only.txt)、[LGPLv3 及所援引的 GPLv3](Licenses/LGPL-3.0-only.txt)，具体版本选择以取得的源文件为准 |
| 仅测试使用 | [NumPy 2.3.5](https://pypi.org/project/numpy/2.3.5/)、[SciPy 1.17.1](https://pypi.org/project/scipy/1.17.1/)、[ssimulacra2 0.3.0](https://pypi.org/project/ssimulacra2/0.3.0/) | 独立开发环境保留各自 BSD 许可与第三方声明。应用不打包这些 Python 模块 |

构建后可在「帮助」面板点「开源许可」查看材料。Resources/ThirdPartyInventory.tsv 逐文件列出资源相对路径、字节数和 SHA-256，供回查实际内容。Pillow 的清单可能涵盖其他平台或可选组件。macOS 包还可能包含 WebP、SharpYUV、AVIF、TIFF、OpenJPEG、zlib-ng、PNG、FreeType、HarfBuzz、Little CMS、Brotli、XCB、Xau、lzma 等依赖。文件清单和上游 SBOM 不能代替对静态链接、适用许可和对应源码的审查。

## 下游分发

- 源码版本不含 CPython、wheel、第三方动态库、测试图片、个人导出记录或安装包。早期历史快照曾跟踪项目自身的 score.dylib 和 metal.dylib，当前标签仅包含它们的构建源码。
- 本地构建默认保留 HEIC 处理能力。准备分发二进制前，需逐一核对实际组件、静态链接、修改、许可兼容性和适用的源代码提供义务。对需要提供对应源码或允许替换、重新链接的组件，应准备匹配的代码、补丁、构建材料和适用的安装信息。仅附下载地址、MIT 文件或签名均不足以完成这项检查。
- 还应按目标地区与用途核实 HEVC 等编解码技术涉及的专利许可。未验证商业分发资质。本版本的二进制分发检查明确拒绝放行。Apple 签名、公证检查独立保留。
