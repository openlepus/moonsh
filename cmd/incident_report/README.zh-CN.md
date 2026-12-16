# 服务器报错，应该先查哪个接口？

[English](README.md) · 简体中文 · [Moonsh 使用指南](../../README.zh-CN.md)

HTTP 5xx 响应突然增多时，单个客户端反复重试也可能让人高估故障范围。这个报告按失败请求数找出优先排查的接口，再统计受影响的客户端数量。

## 运行报告

在 Linux 上使用 MoonBit 稳定版，确保 `PATH` 中有 `printf`、`cut`、`sort` 和 `wc`。在仓库根目录运行以下命令。

```sh
moon run --deny-warn cmd/incident_report
```

[main.mbt](main.mbt) 内置了模拟一分钟流量的 7 条请求记录。每行用制表符分隔时间、客户端 IP、路径和 HTTP 状态码。运行示例无需提供日志文件或连接线上服务。

```text
HTTP 5xx responses    4 of 7
Affected clients      3
Check first           /api/checkout
Failures on route     3
Clients on route      2
```

**先查 `/api/checkout`。** 4 次失败中有 3 次发生在这个接口。客户端 `192.0.2.10` 收到两次 503，`192.0.2.12` 收到一次 502。剩下一次失败发生在 `/api/cart`，第三个客户端收到了 500。

## 报告如何生成

`is_server_error` 筛选状态码为 500–599 的请求。图标缺失导致的 404 只计入请求总数。如果没有符合条件的请求，函数直接返回。

[包配置](moon.pkg) 将 Moonsh 导入为 `@sh`。源码用 `using @sh {type Job, wait}` 引入任务类型和等待函数。三条独立的管道在第一次 `wait` 之前全部启动。即使路径含空格或竖线，每条记录传给 `printf` 时仍是一个完整的参数。

| 任务 | 结果的用途 |
| --- | --- |
| `failed_routes` | 排序后，相同路径相邻。`most_frequent_failure` 逐组统计失败次数，并列时取按字节顺序（`LC_ALL=C`）排在最前的路径。 |
| `affected_clients` | 对 IP 地址去重并计数，得到所有接口受影响的客户端总数。 |
| `clients_by_route` | 对 IP 和路径的组合去重，再由 MoonBit 统计所选接口受影响的客户端数量，每个客户端只计一次。 |

```moonbit nocheck
///|
async fn incident_report(shell : @sh.Shell, rows : Array[String]) -> String {
  let failures = rows.filter(is_server_error)
  if failures.is_empty() {
    return "No HTTP 5xx responses. Requests checked = \{rows.length()}"
  }

  // Keep retries in the request count, but count each affected client once.
  let sh = shell.env({ "LC_ALL": "C" })
  let format = "%s\n"
  let Job(failed_routes) = sh <+ "printf \{format} \{failures} | cut -f3 | sort"
  let Job(affected_clients) = sh <+
    "printf \{format} \{failures} | cut -f2 | sort -u | wc -l"
  let Job(clients_by_route) = sh <+
    "printf \{format} \{failures} | cut -f2,3 | sort -u"

  let (endpoint, peak) = most_frequent_failure(wait <| failed_routes)
  let affected = (wait <| affected_clients).trim()
  let pairs = wait <| clients_by_route
  let impacted = pairs
    .split("\n")
    .count_if(pair => pair.has_suffix("\t\{endpoint}"))
  (
    $|HTTP 5xx responses    \{failures.length()} of \{rows.length()}
    $|Affected clients      \{affected}
    $|Check first           \{endpoint}
    $|Failures on route     \{peak}
    $|Clients on route      \{impacted}
  )
}
```

## 使用限制

示例将一个 IP 地址视为一个客户端，按失败次数确定排查顺序。每条管道都通过命令参数接收样例数据，最多捕获 65,536 字节的输出。处理大型日志时，建议从文件流式读取，先汇总再捕获结果。

[测试用例](main_wbtest.mbt) 覆盖了重试、失败次数并列、路径含空格和竖线，以及没有服务器错误的情况。
