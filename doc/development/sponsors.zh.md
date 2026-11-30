# 爱发电名单维护

GitHub Pages 根目录是[项目主页](https://cyrilpeng.github.io/Venera-Next/)，[赞助者名单](https://cyrilpeng.github.io/Venera-Next/sponsors/) 位于 `sponsors/`，应用读取根目录的 `sponsors.json`。主页、样式和赞助页模板位于 `site/`。这些文件、项目图标或生成脚本合入 `main` 后，「同步赞助者名单」会检查并部署有变化的站点文件。

工作流也会每天检查爱发电。同步以 Pages 上的上一版公开名单核对昵称和人数。读取失败时暂停更新。首次部署时可用 `bootstrap_pages=true`，如果 Pages 上还没有 JSON，就以仓库的兼容名单为准。

公开鸣谢使用爱发电账号昵称。账号改名后，在爱发电后台核对是同一账号，再手动运行「同步赞助者名单」并保留 `dry_run=true`。对照 `sponsor-sync-preview` 中的 `previous.json` 和新生成的 `sponsors.json`，确认只有预期变化后，在 `main` 上用 `dry_run=false` 和 `allow_removal=true` 同步。正式运行会重新查询爱发电，完成后检查线上名单和旧版快照。

收到取消展示请求时，把该账号的爱发电 `user_id` 加入 GitHub Actions secret `AFDIAN_HIDDEN_USER_IDS`。多个 ID 用英文逗号分隔。已公开的条目按上面的预览和确认步骤移除。账号以后改名、续费或转档时仍会被排除。已有 `profiles` 中的昵称隐藏项可以在确认对应账号 ID 并配置 secret 后迁移。

仓库根目录的 `sponsors.json` 是旧版应用和在线名单不可用时的兼容快照。发版时需要更新旧版快照，可以手动运行 `dry_run=false` 和 `refresh_compatibility=true`。批准改名或取消展示的运行会一并刷新快照和 jsDelivr 缓存。只有快照或 README 的置顶鸣谢实际变化时，工作流才会提交仓库文件。

爱发电赞助者接口缺少档位资料时，成功的爱心方案订单也能确认留名资格。名单每个账号只列一次，沿用已有的更高档鸣谢。只能确认曾经赞助时，爱心档内部记录可以留空到期日。

核对 ¥10 爱心档人数时，运行「同步赞助者名单」并启用 `diagnose_love`。任务日志中的 `Love tier reconciliation` 汇总已成功的爱心档订单、对应的不同账号和这些账号在赞助者名单中的去向。自选金额和其他方案实付 ¥10 的订单有各自的计数。核对过程只输出汇总数字。档位变更时，在 `.github/data/afdian_sync.json` 的 `planTiers` 中同步登记发放爱心档留名权益的公开方案 ID。
