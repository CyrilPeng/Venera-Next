# 双渠道赞助名单维护

English: [Sponsor maintenance](sponsors.en.md)

爱发电继续通过官方 API 自动同步；Ko-fi 由维护者提供记录，交给 AI 整理并触发现有 GitHub Actions。名单与网页由 Pages 发布，日常更新不提交真实支付资料或整份名单到主分支。

## 展示规则

新版 App 读取 `sponsors-v4.json`。应用和网站都有爱发电、Ko-fi 两个入口，直接展示「单独鸣谢」，「集体鸣谢」通过次级入口查看：App 打开独立弹窗，网页展开默认收起的区块。App 不显示搜索框或人数统计，网页搜索覆盖两类名单并自动展开匹配的集体昵称。页面不再区分当前和历史。

单独鸣谢先展示置顶组，再展示普通组，使用分隔线区分，不显示置顶标题、金额、皇冠或排名编号。已获得 ¥200 及以上月度档位，或者同一账号累计成功实付达到 ¥200 的赞助者进入置顶组；例如三笔 ¥80 的成功订单合计 ¥240。曾停止续费不会自动结束这项累计权益。两个组和集体名单都按最近一次成功付款从新到旧排列；相同时间按固定匿名身份稳定排序。重复导入不会更新时间或重复累计。

¥10 月度档和单笔不超过 ¥10 的一次性赞助默认集体鸣谢；其他一次性赞助、¥30 月度档为普通单独鸣谢，¥80 月度档及以上保留加粗。累计达到置顶门槛时统一进入单独鸣谢并加粗。后续小额赞助不覆盖已获得的单独鸣谢或加粗权益。

爱发电按 `status=2`、`product_type=0` 识别成功赞助，只用具有稳定 `out_trade_no` 的订单计算累计实付，重复订单 ID 不重复计入。零金额兑换和失败订单不累计。最近付款时间使用 `pay_time`／`create_time` 和账号的 `last_pay_time`，不会使用账号资料的 `update_time`。多月预付只在实际付款时更新顺序。付款时间和金额统计以专用 HMAC 签名绑定来源。

## Ko-fi 的 AI 输入约定

完整字段约定见 [JSON Schema](../../.github/data/kofi_sponsors.schema.json)，空模板见 [example](../../.github/data/kofi_sponsors.example.json)。真实文档通过 Actions secret `KOFI_SPONSORS_JSON` 传入。没有此 secret 时保持之前已经确认的 Ko-fi 记录；初次尚无记录时名单为空。

每个账号一行，核心字段：

| 字段 | 约定 |
| --- | --- |
| `id` | 固定内部编号。优先由稳定平台 ID 确定；访客记录可用经确认邮箱的稳定摘要作为编号。改昵称时沿用，禁止用昵称重新编号。 |
| `name`、`visible` | 只使用经确认可公开的平台昵称；不能使用 PayPal 实名或邮箱作为昵称。隐藏时 `visible=false`、`name=null`。 |
| `acknowledgement`、`emphasis` | `individual`／`collective` 和 `normal`／`bold`，按已获得权益整理。普通一次性赞助不自行折算为月度加粗。 |
| `firstSupportedAt`、`lastSupportedAt` | 已确认最早、最近成功付款的 ISO-8601 时间，必须包含时区；不能填本次导入时间。 |
| `totalPaidCny` | 本 Ko-fi 账号的完整累计实付人民币折算额，使用十进制字符串，最多两位小数；不是本批新增金额。 |
| `highestMonthlyTierCny` | 已获得月度方案的最高人民币档位；一次性赞助填 `"0"`。 |
| `afdianUserId` | 可选，仅在确认同一人后填写，以合并两平台金额和昵称。不同账号同名不能自动合并。 |
| `restoreVisibility` | 可选，仅在本人明确重新公开时设 `true`。明确隐藏仍优先；恢复后下一批应移除此临时指令。 |

`updatedAt` 是本批清单确认时间，不能早于其中的付款时间，不能用过时清单覆盖较新的确认记录。Ko-fi 的人民币折算累计额和档位由用户确认；没有可靠折算依据时不猜测汇率，也不按每天的新汇率改变权益。缺少信息时保留此前确认记录，先标明缺项再处理。

同一账号的累计金额减少时停止正式部署，必须基于退款或更正证据核对预览，再使用 `allow_removal=true` 确认修正。新文档漏掉旧账号不会自动删除；撤下昵称需要保留该账号的一行显式隐藏记录。

## AI 执行步骤

1. 从用户提供的记录中只提取赞助数据；按交易 ID 去重，剔除失败和撤销订单，保持固定账号编号，整理完整累计值。对公开选择、币种折算和跨平台关联使用已有确认信息，不按昵称或备注猜测。
2. 按 Schema 整理 UTF-8 JSON，先核对日期、金额、公开选择。可在本地用 `sponsor_acknowledgements.parse_kofi_document` 和临时验证密钥检查字段，不能将真实身份密钥写入命令或日志。
3. 将文档通过标准输入设置到仓库 secret，不放在 `--body` 命令行参数中：

```powershell
Get-Content -LiteralPath '本次私有清单.json' -Raw -Encoding UTF8 |
  gh secret set KOFI_SPONSORS_JSON --repo CyrilPeng/Venera-Next

gh workflow run sponsors.yml --repo CyrilPeng/Venera-Next --ref main -f dry_run=true
```

4. 用 `gh run list --workflow sponsors.yml` 找到对应提交的预览运行，等待成功，下载 `sponsor-sync-preview`。核对 `sponsors-v4.json`、六种语言的赞助页，以及新旧名单、改名、隐藏和置顶分组的变化。预览中不包含原始输入，账号状态是密文。
5. 如果本轮授权包含更新和部署，预览确认正常后直接触发正式运行，不重复请求授权：

```powershell
gh workflow run sponsors.yml --repo CyrilPeng/Venera-Next --ref main -f dry_run=false
```

6. 等待部署结束，回读 `https://cyrilpeng.github.io/Venera-Next/sponsors-v4.json` 与赞助页面，确认两平台记录、顺序和隐藏选择。向用户报告部署结果及 Ko-fi 清单更新日期。

Actions secret 单条有 48 KB 限制；超过时使用维护者确认的私有数据存放方式，不截断记录，不把真实支付资料转存公开仓库。低频维护不增加导入界面、CSV 转换产品或 Webhook 接收服务。

## 身份与发布保护

原有 `sponsor-sync-state.json` 继续保存爱发电的旧版兼容身份。新增 `acknowledgement-sync-state.json` 以 AES-256-GCM 保存双渠道匿名身份、累计额、付款时间和隐藏选择。公开 feed 每人只有昵称、字重和位置属性，额外提供各来源的名单更新时间。

两份状态使用不同用途的密钥派生和认证数据；身份密钥继续优先使用 `AFDIAN_IDENTITY_SECRET`，未设置时沿用 `AFDIAN_API_TOKEN`。建立基线后必须保持不变；轮换 API token 前先将旧身份密钥保存在独立 secret。相同数据复用密文，不产生无效部署。状态认证、公开基线或输入校验失败时停止发布，保留上一份正确名单。

爱发电取消公开仍使用 `AFDIAN_HIDDEN_USER_IDS`；恢复使用 `AFDIAN_VISIBLE_USER_IDS`。一次性赞助公开确认使用 `AFDIAN_ONE_TIME_PUBLIC_USER_IDS`。Ko-fi 公开和隐藏选择在结构化清单中维护。明确跨平台关联后，隐藏选择对合并后的身份生效。

## 旧版兼容与工作流

继续生成 `sponsors-v3.json` 和旧 `sponsors.json` 的爱发电兼容视图，不向已发布 App 的严格解析器混入新字段或未知档位。明确关联账号的隐藏选择也应用于这两份公开名单、README 鸣谢和仓库旧快照，避免旧版回退后重新显示昵称；爱发电的私有状态仍只记爱发电自身的选择，便于确认后恢复。新版从 v4 读取合并名单；没有新版缓存时可以回退旧地址并提示备用名单，已有 v4 缓存时刷新失败会保留它并提供重试。README 的现有额外鸣谢和仓库旧快照沿用兼容生成路径；完整新名单以应用和网站为准。

现有「同步赞助者名单」工作流每天北京时间 00:15 自动处理爱发电和已保存的 Ko-fi 输入；也支持手动运行及发版渠道调用。`dry_run=true` 只生成预览，`refresh_compatibility=true` 可显式刷新旧仓库快照。网页、样章、脚本、身份状态或分类配置变更通过现有 Pages 流程部署。人工修订 Release 会通知 `main` 刷新官网更新清单，详见[发布后渠道同步](release_readiness.md#发布后渠道同步)。
