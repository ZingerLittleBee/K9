# UI copy

The words in K9.app, the web board, the terminal board and the page of the [hub](hub.md). How things look is in the [Design standard](design.md).

## Strings

- Every visible string in K9.app is a literal key in `macos/Sources/Resources/Localizable.xcstrings`, with its `zh-Hans` value added in the same commit. That includes tooltips and accessibility labels.
- Read the `zh-Hans` value of a key before you reuse it: "Overview" is 概览, a tab of the task, and the page is `tab.overview`, 总览. When the same English needs other Chinese, use a dotted key with `defaultValue`.
- A state is always written with the label from its model type (`displayLabel`, or `title` of `K9TaskState`). Raw values, slugs and server error codes stay out of the interface.
- The state of a task has the same name everywhere: lists, task page, Workbench, boards, notifications, reports and what the K9 Agent says. The labels are in `K9TaskState` and `src/core/task-state.ts`; change both together.
- A key that no code uses any more leaves the catalog in the same commit.

## Style

- **Title Case** for buttons, menu items, tabs, badges, field labels, titles, and the label of an icon-only control. **Sentence case** for everything else: explanations, placeholders, tooltips that explain, notices. A title that is a sentence (an error, a question) keeps sentence case.
- Explanations end with a period. Titles, labels and toasts do not, also when they state an error ("Archived #12", "Couldn't load comments").
- **Buttons** are a verb and its object: "Merge PR", "Start K9 Server". The row of places in the bottom bar of a task (Report, GitHub, Worktree) may use the name of the place, with the full phrase as tooltip. The confirm button repeats the verb of the title. Remove takes something off a list and leaves it on disk or on GitHub, Delete destroys it, Clear empties a field or a whole history.
- **Ellipsis** is `…`, one character. It ends a status line in progress ("Translating…") and a button that always opens a sheet or dialog before it acts ("Reject…", "Merge PR…"); the button in that sheet has none. Placeholders have none.
- **Errors** say "Couldn't <verb> <object>." (无法…), then why if K9 knows, then what to do. The key ends with a period; `K9Toast` drops the last one. The button is Retry (重试).
- **Confirmations** ask a question that names the object ("Remove Heeler?"), then say what is lost and what stays.
- **Empty states** have a short phrase as title ("No Open Terminals", "Select a Comment") and one sentence on what will show up there. In a section that sentence stands alone.
- **Numbers.** Ages, stamps, sizes and money go through `K9Formatter`. Plurals are separate catalog variations.
- **Punctuation.** " · " joins facts, " › " joins a settings path, shortcuts are written ⌃⌥⇧⌘ then the key, with Return as ⏎. Use commas or periods in place of em dashes. Chinese uses full-width punctuation and “”; a shortcut in a tooltip stays in half-width brackets.
- Speak to the person as "you" and call the app K9. Name what they see: "the server", never IPC, snapshot, daemon or a function name.

## Glossary

One idea has one name in each language.

| English | 中文 | Meaning |
| --- | --- | --- |
| Task | 任务 | A PR, issue, evaluation or local job K9 tracks. New Task adds one, never "enqueue" |
| Run | 运行 | One agent working on a task: Run Task, Approve & Run (批准并运行), Stop Run |
| Agent | Agent | The worker K9 starts for a run; it reads code and writes changes |
| Engine | 引擎 | The program that worker runs on, such as Claude or Antigravity. Never "Rex Engine" |
| K9 Agent | K9 Agent | The assistant in the Workbench and the side chat |
| Conversation | 对话 | An exchange with an agent |
| Rex Session | Rex 会话 | A session in Rex; 会话 means nothing else |
| Follow-up | 跟进 | A further message to a task's coding agent |
| Workbench | 工作台 | |
| Side Chat | 侧边对话 | |
| Overview | 总览 | |
| In Progress | 处理中 | Tab of the Overview: approved, or needs no approval, and not merged or closed yet |
| Pending | 待处理 | Tab of the Overview: new, or not approved yet |
| Your Turn | 等你 | Waits for the person at this Mac |
| K9 Is on It | K9 在做 | |
| Waiting on Others | 在等别人 | |
| Stuck | 卡住了 | Your turn: an agent waits for your answer, a run stopped, or conflicts block a merge |
| Ready to Merge | 可以合并 | Your turn: merge the PR, or open one for a local change |
| Check the Results | 看结果 | Your turn: K9 finished a run and you judge it |
| Needs a Go-Ahead | 要不要做 | Your turn: K9 waits for your yes before it goes on |
| Running, Queued | 运行中、排队中 | K9 is on it |
| Auto-Merge | 已开启自动合并 | K9 is on it: it merges as soon as GitHub allows |
| Waiting for a Reply | 等回复 | Waits for the author on GitHub |
| Tracking Only | 仅跟踪 | K9 watches it and does not run it |
| On Hold, Merged, Closed, Archived | 已搁置、已合并、已关闭、已归档 | Nobody's turn |
| Project | 项目 | A group of repositories |
| Repository | 仓库 | Its name alone in rows, `owner/name` where it is chosen |
| Pull Request, PR | PR | The page is Pull Requests in both languages |
| Issue | Issue | |
| Evaluation | 评估 | Never "Feature Evaluation" |
| Draft | 草稿 | Text for GitHub that waits for approval |
| Quality Gate | 质量门禁 | A check a change must pass |
| Blind Spots | 未覆盖 | What a run could not check |
| Verification | 验证 | Verdicts: Verified 已验证, Verified with Notes 已验证，有备注, Verification Failed 验证未通过. Verification Passed 验证通过 covers both passing verdicts where the exact one is already on the page |
| Requirement | 需求 | One thing the issue or instruction asks for, as a verification checked it: Done 已完成, Partly Done 部分完成, Not Done 未完成, Left Out 有意不做 |
| Screenshot | 截图 | "Shot 3" (图 3) only as a number on a thumbnail or tag |
| Simulator | 模拟器 | |
| Preview | 预览 | |
| Worktree | Worktree | |
| Base Branch | 基准分支 | |
| Monitor, Watch | 监视 | K9 keeps an eye on a repository or a task |
| Open Task | 打开任务 | The way from anywhere to the page of a task |
| Live Rex | 实时 Rex | Terminals inside K9: Open in Live Rex. The other app: Open in Rex.app |
| Terminals | 终端 | The title of the list of tabs in Live Rex |
| Hold, Resume | 搁置、恢复 | Put one task aside, take it up again |
| Pause, Resume | 暂停、恢复 | Stop polling or a whole project for a while |
| Rerun | 重跑 | Start a finished or failed run again |
| Retry | 重试 | Try a failed load or request again |
| Approve, Reject | 批准、拒绝 | Never 审批 or 驳回 |
| Review Thread | 评审评论 | |
| Hands-on Test | 实测 | |
| Stalled | 已停滞 | A run that stopped making progress |
| Restack | 整理 | |
| Archive, Restore | 归档、取消归档 | |
| Merge, Auto-Merge | 合并、自动合并 | |
| Required CI | 必要 CI | The checks GitHub requires before a merge into the base branch |
| Autonomy | 自治 | The setting is 自治策略 |
| Provider, API Provider | 通道、API 通道 | An API account |
| API Key | API key | |
| Memory | 记忆 | |
| Skill | Skill | |
| K9 Server | K9 服务 | |
| Sync, Polling | 同步、轮询 | |
| Hub | Hub | The service that shows the runs of all machines on a web page, titled Remote Runs (远程运行) |
| No Contact Since | 失联 | A run whose machine has not reported for ten minutes |
| No Findings, Minor Findings, Blocking Findings | 无发现、有次要发现、有阻塞问题 | Outcome of an adversarial review on the page of the hub |
