# 项目维护入口

## Ko-fi 赞助名单

处理用户提供的 Ko-fi 名单时，先阅读 [赞助维护说明](doc/development/sponsors.zh.md)，按 [.github/data/kofi_sponsors.schema.json](.github/data/kofi_sponsors.schema.json) 整理结构化清单。使用固定账号编号、真实成功付款时间和经确认的累计金额；公开选择和跨平台关联不能按昵称猜测。

真实清单通过 `KOFI_SPONSORS_JSON` Actions secret 传入，按文档先预览再部署。公开仓库只提交代码、规则和空示例，不提交原始 CSV、邮箱、账号 ID、金额或真实私有清单。不为低频名单维护添加导入界面、CSV 转换产品或 Webhook 服务。
