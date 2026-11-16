///|
/// 全局键盘命令表（`Program::with_commands`）：不依赖焦点载体的快捷键。
///
/// 背景（差距分析 §2.1）：此前只有 3 个快捷键（撤销/重做/面板），且全部
/// 挂在 `@views.button` 上——按钮不在视口或被遮挡时快捷键就失效。
/// 这张表把保存/打开/导出/运行/工作区切换/底栏折叠补齐为**程序级**绑定。
///
/// 每条绑定注册 **meta（macOS）与 control（Windows/Linux）两个变体**——
/// `KeyboardShortcut::matches` 对修饰键做精确相等比较，双注册是既定口径
/// （与顶栏按钮上的撤销/重做一致）。命令面板（Cmd/Ctrl+K）仍留在顶栏
/// 按钮上，避免同一快捷键双触发。

///|
/// 「重载插件列表」的命令（供 web 端从 wasm 外部驱动 app update）。
///
/// **为什么需要它**：web 端插件就绪后，宿主必须重新加载插件列表并更新
/// model。wasm 的 import 是单向的，JS 无法直接驱动 app 的 update；宿主
/// 侧的定时器重试也救不了（静止时浏览器事件循环不派发定时器）。
///
/// 故走「宿主导出函数 → `AppRuntime::dispatch_action_command` → 本命令
/// → `dispatch(消息)`」这条**同步**路径：它直接调 runtime 的 dispatch
/// 闭包，不依赖 rAF。
///
/// **命令本身必须稳定**：`dispatch_action_command` 按 `Eq` 比对整个
/// `ActionCommand`（含 label / group / shortcut），故这里**不用 i18n
/// 文案**（会随语言变，导致匹配不上），用固定字符串。
pub fn plugin_reload_command() -> @core.ActionCommand {
  @core.ActionCommand::new(
    intent=@core.Activate,
    label="Reload plugins",
    group="Studio",
    description="Reload the WASM plugin list.",
  )
}

///|
pub fn studio_program_commands(
  model : Model,
) -> Array[@moui.ProgramCommand[Msg]] {
  let t = translator(model)
  let commands : Array[@moui.ProgramCommand[Msg]] = []
  let bind = fn(
    key : String,
    shift : Bool,
    label_key : String,
    intent : @core.CommandIntent,
    enabled : Bool,
    message : Msg,
  ) {
    for meta in [true, false] {
      commands.push(
        @moui.ProgramCommand::new(
          command=@views.ActionCommand::new(
            intent~,
            label=text(t, label_key),
            shortcut=Some(
              @core.KeyboardShortcut::new(
                key~,
                modifiers=@core.KeyModifiers::new(shift~, control=!meta, meta~),
              ),
            ),
            enabled~,
            group="Studio",
          ),
          message~,
        ),
      )
    }
  }
  // ── 补全键盘（H3）────────────────────────────────────────
  // 弹层展开时，方向键/Enter/Tab 属于补全——必须排在整表最前
  //（含查找组的 Enter/Esc 之前）：弹层展开 = 用户正在敲词，这是当下
  // 唯一有意义的动作。Esc 关弹层的原绑定在表后段，互斥场景不抢。
  let completion_active = model.code_ui.completion_open
  bind(
    "ArrowDown",
    false,
    "app.code.completion.next",
    Activate,
    completion_active,
    CodeUiOp(@code.CompletionMove(1)),
  )
  bind(
    "ArrowUp",
    false,
    "app.code.completion.prev",
    Activate,
    completion_active,
    CodeUiOp(@code.CompletionMove(-1)),
  )
  bind(
    "Tab",
    false,
    "app.code.completion.accept",
    Activate,
    completion_active,
    CompletionAcceptSelected,
  )
  bind(
    "Enter",
    false,
    "app.code.completion.accept",
    Submit,
    completion_active,
    CompletionAcceptSelected,
  )
  // ── 文件内查找/替换（H2）────────────────────────────────────
  // 绑定必须排在整表**最前**：`find_shortcut` 按序首中——查找态下
  // Enter（下一个命中）要压过全局「运行」（同键 Enter）、Esc（关闭查找）
  // 要压过积木值取消/补全收起（同为 Escape）。⌘F 只在代码工作区启用；
  // AI 会话搜索的 ⌘F 只在 PsAi 启用，两者互斥不冲突。
  let find_enabled = model.workspace is WsCode
  let find_active = find_enabled && model.code_ui.find_open
  bind("f", false, "app.code.find", Activate, find_enabled, FindOpen)
  bind("g", false, "app.code.find.next", Activate, find_active, FindNext)
  bind("g", true, "app.code.find.prev", Activate, find_active, FindPrev)
  bind("Enter", false, "app.code.find.next", Submit, find_active, FindNext)
  bind("Escape", false, "app.code.find.close", Cancel, find_active, FindClose)
  // ⌘/ 行注释切换（H4）：只在代码工作区启用。
  bind(
    "/",
    false,
    "app.code.comment.toggle",
    Activate,
    find_enabled,
    ToggleLineComment,
  )
  // ⌘⇧F 规范化（H8）：把当前 handler 草稿按 IR 规范渲染（丢弃手改——
  // 这就是「格式化」在投影语义下的诚实形态：IR 是唯一事实源）。
  // 只在 DSL 外观启用：MoonBit 外观是只读投影，格式化走外部 moon fmt
  //（native），Web 如实不可用。
  bind(
    "f",
    true,
    "app.command.code.restore",
    Activate,
    find_enabled && model.code_appearance is AppDsl,
    RestoreCodeDraft,
  )
  let has_selection = model.selected_control != ""
  bind("s", false, "app.command.file.save", Submit, true, SaveRequested)
  bind("o", false, "app.command.file.open", Activate, true, OpenRequested)
  bind("e", false, "app.command.file.export", Submit, true, ExportRequested)
  bind("Enter", false, "app.command.run.start", Submit, true, RunStart)
  // 撤销/重做：从按钮载体迁移到全局表（按钮壳的 stack 顶对齐导致图标
  // 偏上；全局表接管快捷键后按钮恢复与芯片对齐的 icon_button）
  bind("z", false, "app.edit.undo", Undo, true, Undo)
  bind("z", true, "app.edit.redo", Undo, true, Redo)
  // 命令面板：Ctrl/Cmd+K
  bind("k", false, "app.command.open", Activate, true, CommandPaletteOpen)
  // Ctrl+Space：补全候选（编辑器情报）
  bind(
    " ",
    false,
    "app.command.code.complete",
    Activate,
    true,
    TriggerCompletion,
  )
  // 新建 AI 会话 / 会话搜索（M6,对白转录）：meta+control 双注册由 bind 统一
  bind(
    "n",
    false,
    "app.command.ai.new_session",
    Activate,
    true,
    AiSessionOp(AiSessionCreate(civil_seconds(model.clock))),
  )
  bind(
    "f",
    false,
    "app.command.ai.search_sessions",
    Activate,
    model.perspective is PsAi,
    AiUiOp(@ai.ToggleSessionSearch),
  )
  bind(
    "1",
    false,
    "app.command.perspective.visual",
    Activate,
    true,
    SetPerspective(PsVisual),
  )
  bind(
    "2",
    false,
    "app.command.perspective.code",
    Activate,
    true,
    SetPerspective(PsCode),
  )
  bind(
    "3",
    false,
    "app.command.perspective.ai",
    Activate,
    true,
    SetPerspective(PsAi),
  )
  bind("j", false, "app.command.bottom.toggle", Activate, true, ToggleBottom)
  // Ctrl+T：底栏切到终端页签（M8 用户反馈：键盘直达终端）
  bind(
    "t",
    false,
    "app.command.bottom.terminal",
    Activate,
    true,
    SetBottomTab(BtTerminal),
  )
  // Ctrl+Shift+T：关闭终端（kill PTY + 收起页签）——开关全程键盘可达
  bind(
    "t",
    true,
    "app.command.bottom.terminal.close",
    Activate,
    true,
    TerminalTabClose,
  )
  bind(
    "d",
    false,
    "app.command.control.duplicate",
    Activate,
    has_selection,
    DuplicateControl(model.selected_control),
  )
  // ── 画布交互键盘（G7.2 P3e）────────────────────────────────────
  // 复制/粘贴（Ctrl+C / Ctrl+V,编辑器内部的剪贴板优先由编辑器消费）
  bind(
    "c",
    false,
    "app.command.control.copy",
    Activate,
    has_selection,
    CopySelectedControl,
  )
  bind(
    "v",
    false,
    "app.command.control.paste",
    Activate,
    model.control_clipboard is Some(_),
    PasteControl,
  )
  // 置顶/置底（Ctrl+] / Ctrl+[）
  bind(
    "]",
    false,
    "app.command.control.front",
    Activate,
    has_selection,
    BringToFront(model.selected_control),
  )
  bind(
    "[",
    false,
    "app.command.control.back",
    Activate,
    has_selection,
    SendToBack(model.selected_control),
  )
  // 多选模式开关（Ctrl+M;命中切换成员,方向键整组微调）
  bind(
    "m",
    false,
    "app.command.control.multi",
    Activate,
    true,
    ToggleMultiSelectMode,
  )
  // F5：继续到断点（G7.4 断点调试）
  bind(
    "F5",
    false,
    "app.command.run.to_breakpoint",
    Activate,
    model.run is Some(_),
    RunToBreakpoint,
  )
  // 方向键微调（1px/按;多选模式下整组移动）
  bind(
    "ArrowLeft",
    false,
    "app.command.control.nudge.left",
    Activate,
    has_selection,
    NudgeControl(model.selected_control, -1, 0),
  )
  bind(
    "ArrowRight",
    false,
    "app.command.control.nudge.right",
    Activate,
    has_selection,
    NudgeControl(model.selected_control, 1, 0),
  )
  bind(
    "ArrowUp",
    false,
    "app.command.control.nudge.up",
    Activate,
    has_selection,
    NudgeControl(model.selected_control, 0, -1),
  )
  bind(
    "ArrowDown",
    false,
    "app.command.control.nudge.down",
    Activate,
    has_selection,
    NudgeControl(model.selected_control, 0, 1),
  )
  // ── 积木域键盘（Scratch/IDE 口径）────────────────────────────────────
  //
  // 判据用 `selected_block >= 0`（选中了积木）而不是「在积木工作区」：
  // 选中态本身就是「用户正在编辑积木」的可靠信号，而工作区可能在代码页。
  // 三条都**只在有积木选中时**启用——否则 Delete 会变成「删掉一个看不见
  // 的东西」，那是危险的空操作。
  let has_block = model.selected_block >= 0
  bind(
    "ArrowUp",
    false,
    "app.command.block.prev",
    Activate,
    has_block,
    SelectBlockStep(-1),
  )
  bind(
    "ArrowDown",
    false,
    "app.command.block.next",
    Activate,
    has_block,
    SelectBlockStep(1),
  )
  bind(
    "Delete",
    false,
    "app.command.block.delete",
    Activate,
    has_block,
    DeleteBlock,
  )
  bind(
    "Backspace",
    false,
    "app.command.block.delete",
    Activate,
    has_block,
    DeleteBlock,
  )
  bind(
    "d",
    false,
    "app.command.block.duplicate",
    Activate,
    has_block,
    DuplicateBlock,
  )
  bind(
    "Enter",
    true,
    "app.command.block.commit",
    Submit,
    has_block,
    CommitBlock,
  )
  // 「运行这一块」（Scratch 的点击运行）：Cmd/Ctrl+R。
  // **不能用 Cmd+Enter**——那个已经给了「提交积木编辑」，同一组合绑两条
  // 命令会双触发（`ActionCommandMap` 按 key 匹配，不按 intent 去重）。
  bind("r", false, "app.run.single", Activate, has_block, RunSingleBlock)
  // Escape 取消**值编辑**：只在值编辑进行中启用。值编辑是个「就地小输入」，
  // 没有取消路径的话用户只能提交（或点走），而提交会改 IR——想放弃却改了。
  bind(
    "Escape",
    false,
    "app.command.block.cancel_value",
    Activate,
    model.blocks_ui.block_value_edit is Some(_),
    BlocksUiOp(@blk.BlockValueCancel),
  )
  // Escape 收起**补全弹层**：`completion_open` 此前只有「打开」没有「关闭」
  // 的生产者（`CodeUiOp(@code.DismissCompletion)` 有处理分支却没人发），于是弹出后按 Esc
  // 关不掉——只能选中某一项或点走。与值编辑的 Escape 是**互斥**的两态
  // （补全弹层与值编辑不会同时在），所以同一个键不会双触发。
  bind(
    "Escape",
    false,
    "app.command.code.dismiss_completion",
    Activate,
    model.code_ui.completion_open,
    CodeUiOp(@code.DismissCompletion),
  )
  // Escape 放弃会话行内改名（M6）：与补全/值编辑互斥（AI 模式左栏编辑态）
  bind(
    "Escape",
    false,
    "app.command.ai.dismiss_rename",
    Activate,
    model.ai_ui.session_rename is Some(_),
    AiUiOp(@ai.ClearRename),
  )
  // 「重载插件列表」：**无快捷键**的程序级命令（web 端从 wasm 外部驱动
  // app update 的唯一入口——见 `plugin_reload_command` 的说明）。
  // 不用 `bind`（它强制绑快捷键 + i18n label），这里直接 push 一个
  // **固定**的 command（`Eq` 匹配需要稳定性）。
  commands.push(
    @moui.ProgramCommand::new(
      command=plugin_reload_command(),
      message=PluginsLoadRequested,
    ),
  )
  commands
}
