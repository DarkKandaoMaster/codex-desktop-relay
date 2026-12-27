# codex-desktop-relay

ChatGPT 浏览器扩展很方便。

但是 Codex CLI 至今连不上浏览器扩展...

导致很多 agent 调用 Codex CLI 控制不了浏览器。

那我来解决一下！

这是一个可以让任意 agent 调用 Codex 桌面端的 skill！Mac 和 Windows 都能用。

原理是用一个特殊链接（codex://…?prompt=…）把消息填进 Codex 的输入框，再模拟按回车发出去。  
然后读它在本机存的对话记录，看它回复了什么。  

使用示例：  
“你调用 /codex-desktop-relay，去我钉钉上看看。”  
“你调用 /codex-desktop-relay，去我浏览器上看看。”  

https://x.com/KandaoMaster/status/2127766288118534311