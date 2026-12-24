<p align="center">
  <img src="docs/images/velos.svg" width="100%" alt="Velos：同一片湖从清晨到夜里，每种光截一张，挂到屏幕顶上的绳子上">
</p>

<p align="center">把屏幕上的内容截下来，马上就能用。</p>

<p align="center">
  <a href="https://github.com/SkuraSshly/Velos/releases/latest"><b>下载</b></a> ·
  <a href="docs/使用说明.md">使用说明</a> ·
  <a href="docs/更新说明.md">更新说明</a>
</p>

Velos 是 Mac 菜单栏里的截图工具，能截图标注、截长图、录屏、翻译屏幕上的文字。用 Swift 写成，下载约 4 MB，默认不联网。

## 功能

### 截图 <kbd>⌥ A</kbd>

<img src="docs/images/annotate.avif" width="100%" alt="选中地图窗口，直接在上面圈出山顶，写上「傍晚在这儿看日落」">

框选一块，或者单击选中整个窗口，直接在原位标注：方框、箭头、画笔、文字、序号、马赛克。完成后自动复制，也可以保存成文件，或钉在屏幕上对照着看。

### 晾衣绳 <kbd>⌥ F</kbd>

<img src="docs/images/clothesline.avif" width="100%" alt="几张截图用夹子挂在屏幕顶上的绳子上，把刚圈好的地图拖进聊天窗口">

刚截的图会挂在屏幕顶上的一根绳子上。单击复制，按住空格预览，拖进聊天窗口或文档就发过去，用完就从绳上拿走。平时绳子收起来，按住 <kbd>⌥</kbd> 把鼠标推到屏幕最上面就会放下来，按不惯 <kbd>⌥</kbd> 可以在设置里换一个键。

### 长截图

<img src="docs/images/long-capture.avif" width="100%" alt="往下滚着读《桃花源记》，右边是边滚边拼好的整篇长图">

框选后点工具栏上的剪刀，照常滚动页面，Velos 边滚边拼。也可以点「自动滚动」，让它自己慢慢滚到底。

### 录屏 <kbd>⌥ S</kbd>

<img src="docs/images/recording.svg" width="100%" alt="红框里正在录一场日落，下方是计时、暂停和停止">

录一块区域或整个屏幕，可以带上系统声音和麦克风，能暂停，录完可以导出 GIF。红框和控制条不会录进视频。

### 截屏翻译 <kbd>⌥ D</kbd>

<img src="docs/images/translate.avif" width="100%" alt="夜里读一首英文诗，旁边的窗口里是识别出的原文和中文译文">

框选文字，松开鼠标就出译文。识别和翻译默认都在本机完成，不用注册，也不花钱。想用别的翻译，可以在设置里填自己的 Key，支持腾讯、火山、百度、有道、DeepL、微软、Claude 和兼容 OpenAI 的大模型。

截图、录屏、翻译的快捷键加上 <kbd>⇧</kbd> 就是全屏。快捷键都能在设置里改。

## 安装

需要 macOS 15 或更新的系统，以及 Apple 芯片的 Mac。

1. [下载最新的 dmg](https://github.com/SkuraSshly/Velos/releases/latest)，打开后把 Velos 拖进「应用程序」。
2. 打开 Velos。它没有经过 Apple 公证，第一次会被 macOS 拦下：到 **系统设置 › 隐私与安全性**，在页面下方点 **仍要打开**，以后就不会再拦。
3. 设置窗口打开后，macOS 会问要不要下载中文和英文的翻译语言包，按提示下载，之后翻译不用联网。
4. 在 **设置 › 通用** 里给「屏幕录制权限」授权，然后重新启动 Velos。

要翻译日语、韩语等其他语言，到 **设置 › 截屏翻译 › 离线语言包** 里选一种下载，一共支持 20 种。没提前下载也没关系，第一次翻译到那种语言时 macOS 会再问一次。

不想用了，照着 [卸载说明](docs/卸载说明.md) 可以删干净。

## 隐私

- 截图、录屏、文字识别和 Apple 翻译都在本机完成。语言包由 macOS 从 Apple 下载。
- 只有你自己启用并填了 Key 的翻译服务，才会收到要翻译的文字，不会收到截图。Key 存在钥匙串里。
- 没有账号、统计和崩溃上报。检查更新默认关闭，打开后也只向 GitHub 查询最新版本号。

## 从源码构建

只需要 Xcode 命令行工具（`xcode-select --install`），没有第三方依赖。

```bash
git clone https://github.com/SkuraSshly/Velos.git
cd Velos
./run.sh        # 编译并打开
./test.sh       # 单元测试
./package.sh    # 打包成 dmg 和 zip
```

## 致谢

- 晾衣绳移植自 Alejandro Buján 的 [Tendedero](https://github.com/alejandrobujan/tendedero)，部分功能参考了它的修改分支 [Picline](https://github.com/Xinguangcuican/Picline)。
- 液态玻璃移植自 Bilal Abdullah Gürşen 的 [Liquid Glass UI](https://github.com/bilalgursen/liquid-glass)。

它们都是 MIT 许可，版权声明见 [第三方声明](THIRD_PARTY_NOTICES.md)。Velos 也以 [MIT 许可](LICENSE) 开源。
