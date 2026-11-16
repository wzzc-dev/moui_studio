///|
/// MoUI Studio 应用装配：Program 组合根 + 文件服务流（保存/打开/导出）
/// + 真实 provider 派发。平台入口只负责把 provider_submit 与 timer 接上。

///|
/// 测试辅助：置 MoonBit 代码草稿（M6① 着色分派验证用；生产路径由
/// sync_code_draft 按 IR 播种，不手置草稿）。
pub fn update_moonbit_draft_for_test(model : Model, draft : String) -> Model {
  { ..model, code_draft: draft, }
}

///|
/// 提案 system prompt（真实 provider 用；从领域包转出，入口只认 app）。
pub fn proposal_system_prompt() -> String {
  @proposals.proposal_system_prompt()
}

///|
/// 纯聊天 system prompt（G1）：简短、跟随用户语言、可含 markdown。
pub fn chat_system_prompt() -> String {
  "You are the built-in assistant of MoUI Studio, a visual programming IDE. Answer briefly and helpfully in the user's language (Chinese or English). Markdown is allowed. You are chatting, not generating proposals: never emit structured proposal JSON."
}

///|
/// 纯聊天的多轮上下文（G1）：当前会话最近 6 条 user/assistant 消息
/// （用户气泡 + AI markdown 回复；提案/错误卡不进历史）。
pub fn chat_history(model : Model) -> Array[(String, String)] {
  let session = model.ai_sessions.current()
  let collected : Array[(String, String)] = []
  for card in session.cards {
    match card.kind {
      CardUserPrompt =>
        if card.body != "" {
          collected.push(("user", card.body))
        }
      CardExplanation =>
        if card.body != "" && card.settled {
          collected.push(("assistant", card.body))
        }
      _ => ()
    }
  }
  // 截尾：只保留最近 6 条
  let start = if collected.length() > 6 { collected.length() - 6 } else { 0 }
  let history : Array[(String, String)] = []
  for i in start..<collected.length() {
    history.push(collected[i])
  }
  history
}

///|
/// 语言持久化键（SettingsServices）。
pub const LANGUAGE_SETTINGS_KEY : String = "studio.language"

///|
/// 确保 .studio/ 目录存在（G7.4.2 修复：ai_sessions/projects 写入前
/// 必须有目录，FileServices.write_text 不会自动创建中间目录）。
fn ensure_studio_dir() -> Unit {
  if !@x/fs.path_exists(".studio") {
    @x/fs.create_dir(".studio") catch {
      _ => ()
    }
  }
}

///|
/// 服务闭包与请求规格的类型定义已收编进内核服务注册表
/// （`kernel/services.mbt`，M1 插件化）；这里保留公开别名，既有引用零改动。
pub type ProviderRequestSpec = @kernel.ProviderRequestSpec

///|
pub type ProviderSubmit = @kernel.ProviderSubmit

///|
pub type CompileSubmit = @kernel.CompileSubmit

///|
pub type LaunchSubmit = @kernel.LaunchSubmit

///|
/// 产物旁路动作 → 成功 toast 的 i18n 键（三种动作各说各的事实）。
pub fn artifact_done_key(what : ArtifactAction) -> String {
  match what {
    ArtifactCopy => "app.compile.path_copied"
    ArtifactReveal => "app.compile.revealed"
    ArtifactLaunch => "app.compile.launched"
    ArtifactAiCopy => "app.ai.copied"
    ArtifactAiCodeCopy => "app.ai.code.copied"
  }
}

///|
/// 服务流入口（**供组合根与测试共用**）：把启动执行器也一并接进来。
///
/// 为什么单独一层：`update_with_provider` 是内部实现，签名会随服务增长而
/// 变；测试要验证「RunArtifact 真的走到启动通道」就得有个稳定入口。
/// 这层不做任何转换，只是把 `LaunchSubmit` 显式传进去。
pub fn update_with_launch_for_test(
  model : Model,
  msg : Msg,
  services : @services.AppServices,
  launch_submit : LaunchSubmit,
) -> (Model, @moui.Effect[Msg]) {
  update_with_provider(
    model,
    msg,
    services,
    @kernel.noop_provider_submit,
    launch_submit,
    _tag => (),
  )
}

///|
/// 文件服务流：保存 / 打开 / 导出独立应用 / 产物旁路动作。
pub fn update_with_services(
  model : Model,
  msg : Msg,
  services : @services.AppServices,
  pty~ : @kernel.PtyService[Msg] = @kernel.PtyService::unavailable(),
  plugin_bridge~ : @plugin_contract.PluginBridge = @plugin_contract.PluginBridge::unavailable(),
) -> (Model, @moui.Effect[Msg]) {
  match msg {
    // 终端（M5）：PTY 输出增量喂屏；派生回执挂句柄；输入行经服务写出；
    // 关闭 = kill + 句柄清空（屏保留回看）
    TerminalOutput(text) => {
      model.terminal.feed_output(text)
      // 新输出 → 终端屏滚动跟随到底部（用户反馈②）：offset = 内容底部
      //（行数×行高，容器 clamp 到精确底部）——**不用 1e9 巨值**（收起/
      // 重开重挂载时的巨值 offset 处理是卡死嫌疑，M9-fix 排查中）
      model.terminal_scroll = @geometry.Point::new(
        x=0.0,
        y=(model.terminal.screen.length().to_double() + 1.0) * 16.0,
      )
      model.terminal_scroll_seq = model.terminal_scroll_seq + 1
      (model, @moui.Effect::none())
    }
    TerminalSpawned(handle) => {
      model.terminal.handle = handle
      (model, @moui.Effect::none())
    }
    // 终端页签关闭（M8）：kill PTY + 开关复位 + 页签退选到 Console +
    // 底栏收起（屏保留回看；重开 = 再点页签，重派生条件自动成立）
    TerminalTabClose =>
      match model.terminal.handle {
        Some(handle) => {
          model.terminal.session_closed()
          model.terminal_open = false
          (
            { ..model, bottom_tab: BtConsole, bottom_open: false, },
            @moui.Effect::dispatch(_emit => (pty.kill)(handle)),
          )
        }
        None => {
          model.terminal_open = false
          (
            { ..model, bottom_tab: BtConsole, bottom_open: false, },
            @moui.Effect::none(),
          )
        }
      }
    // 终端直连键入（M8 交互式）：键盘/输入法透传，字节序列直接写 PTY
    //（回显由 PTY 输出流返回——真终端语义，不本地回显）
    TerminalWrite(seq) =>
      match model.terminal.handle {
        Some(handle) =>
          if pty.available {
            (model, @moui.Effect::dispatch(_emit => (pty.write)(handle, seq)))
          } else {
            (model, @moui.Effect::none())
          }
        None => (model, @moui.Effect::none())
      }
    TerminalClose =>
      match model.terminal.handle {
        Some(handle) => {
          model.terminal.session_closed()
          if pty.available {
            (model, @moui.Effect::dispatch(_emit => (pty.kill)(handle)))
          } else {
            (model, @moui.Effect::none())
          }
        }
        None => (model, @moui.Effect::none())
      }
    // 流式分片（M4）：追加进当前会话的流式卡。已停止（ai_streaming=false）
    // 后的残余分片直接忽略（干净截断）。放导出层而非包装闭包——测试与
    // 生产默认臂都经这里，消息流可断言。
    StreamChunk(chunk) =>
      if model.ai_streaming {
        model.ai_sessions.append_to_last_card(chunk)
        // 流式追加也是新内容：跟随态下时间线贴底
        (follow_transcript(model), @moui.Effect::none())
      } else {
        (model, @moui.Effect::none())
      }
    StopGeneration => {
      // 截断：停止标志复位 + 流式卡标记已停止（「已停止」回执）
      let session = model.ai_sessions.current()
      let total = session.cards.length()
      let cards : Array[AiCard] = []
      let mut index = 0
      for card in session.cards {
        if index == total - 1 && !card.settled {
          cards.push(AiCard::{
            ..card,
            settled: true,
            settled_note: "app.ai.stopped",
          })
        } else {
          cards.push(card)
        }
        index = index + 1
      }
      model.ai_sessions.amend({ ..session, cards, })
      ({ ..model, ai_streaming: false, }, @moui.Effect::none())
    }
    // 复制产物路径：走系统剪贴板（native 是 NSPasteboard，Web 是可用的
    // navigator.clipboard 垫片）。成功/失败都回一条 ArtifactActionDone，
    // 让 notice 如实说话——静默失败会让用户以为「复制了」。
    // 工程树点文件（M8 反馈）：读文件内容 → 只读查看器。读取在服务层，
    // 选中/取消的纯转移照走 update_pure。
    SelectProjectFile(rel) => {
      let (next, effect) = update_pure(model, msg)
      // 路径走 `tree_abs_path` 单一漏斗:工作区导入时 rel 是**工作区相对**
      // 路径（根上的 gradlew 与成员目录同处一个命名空间）,单模块导入时
      // 与工程相对路径逐字相同——旧行为零变化。
      let read_effect = match tree_abs_path(model, rel) {
        Some(path) =>
          services
          .files()
          .read_text(path)
          .effect(map=r => ProjectFileLoaded(rel, r))
        None => @moui.Effect::none()
      }
      (next, @moui.Effect::batch([effect, read_effect]))
    }
    // 资源管理器点文件（单树多根）:与 `SelectProjectFile` 同形,**必须带
    // 读取臂**。
    //
    // 回归:这个变体的状态转移在 `update_shell_msgs`（纯转移层）,那一层
    // 返回 `Some` 就终止了链——服务层的读取 effect 从来没机会跑。症状是
    // 「点了文件,选中态变了但代码编辑区一直空着」（用户实测反馈）。
    // 纯状态留在纯层、读盘留在服务层,两边都要有这一条。
    SelectProjectFileAt(index, rel) => {
      ignore(index)
      let (next, effect) = update_pure(model, msg)
      let read_effect = match tree_abs_path(next, rel) {
        Some(path) =>
          services
          .files()
          .read_text(path)
          .effect(map=r => ProjectFileLoaded(rel, r))
        None => @moui.Effect::none()
      }
      (next, @moui.Effect::batch([effect, read_effect]))
    }
    // 保存工程文件（试用反馈：点开的文件可编辑,保存写回磁盘）。
    SaveProjectFile =>
      match active_project_file(model) {
        Some((doc, buffer)) =>
          match tree_abs_path(model, doc.resource) {
            Some(path) =>
              (
                model,
                services
                .files()
                .write_text(path, buffer.draft)
                .effect(map=r => ProjectFileSaveFinished(doc.resource, r)),
              )
            None => (model, @moui.Effect::none())
          }
        None => (model, @moui.Effect::none())
      }
    // 插件管理（G7.3）：禁用 = 过滤贡献项入口（状态保留,非运行时卸载）。
    TogglePlugin(id) => {
      let next : Array[String] = if plugin_active(model, id) {
        let added = model.plugin_disabled + [id]
        added
      } else {
        let removed : Array[String] = []
        for existing in model.plugin_disabled {
          if existing != id {
            removed.push(existing)
          }
        }
        removed
      }
      let toggled = { ..model, plugin_disabled: next, }
      // 归一化:禁用终端/AI 时若正停在其入口,先退回无害页签/模式/页。
      // 右栏的 RvAi 归一化收在 `normalize_disabled_plugins`（boot 恢复同源）。
      let normalized = if id == "terminal" &&
        !plugin_active(toggled, "terminal") &&
        toggled.bottom_tab is BtTerminal {
        { ..toggled, bottom_tab: BtAudit, }
      } else if id == "ai" &&
        !plugin_active(toggled, "ai") &&
        toggled.perspective is PsAi {
        normalize_disabled_plugins(apply_perspective_preset(toggled, PsVisual))
      } else {
        normalize_disabled_plugins(toggled)
      }
      (
        normalized,
        services
        .settings()
        .write(PLUGINS_SETTINGS_KEY, encode_plugin_disabled(normalized))
        .effect(map=_ => Msg::Noop),
      )
    }
    PluginsLoaded(result) =>
      match result {
        Success(payload) => {
          let restored = {
            ..model,
            plugin_disabled: decode_plugin_disabled(payload.unwrap_or("")),
          }
          // 与 Toggle 同款归一化（boot 恢复也可能带来禁用态）
          let normalized = if !plugin_active(restored, "terminal") &&
            restored.bottom_tab is BtTerminal {
            normalize_disabled_plugins({ ..restored, bottom_tab: BtAudit, })
          } else if !plugin_active(restored, "ai") &&
            restored.perspective is PsAi {
            normalize_disabled_plugins(
              apply_perspective_preset(restored, PsVisual),
            )
          } else {
            normalize_disabled_plugins(restored)
          }
          (normalized, @moui.Effect::none())
        }
        Failure(_) | Cancelled => (model, @moui.Effect::none())
      }
    // === WASM 插件系统（M8）===
    // 请求加载插件：经 Effect::dispatch 在**后台 worker**上跑（插件是
    // 不受信任的代码，绝不能在 UI 线程同步执行）——回执经
    // PluginsScanned 送回 update。
    PluginsLoadRequested =>
      if plugin_bridge.is_available() {
        (
          model,
          @moui.Effect::dispatch(fn(emit) {
            (plugin_bridge.load)(fn(results) { emit(PluginsScanned(results)) })
          }),
        )
      } else {
        (model, @moui.Effect::none())
      }
    // 扫描/加载回执：写进状态切片。坏插件不阻断好插件（切片逐条处理）。
    PluginsScanned(results) =>
      (
        apply_plugin_scan(model, results, plugin_bridge.is_available()),
        @moui.Effect::none(),
      )
    // 插件面板视图协议到达：缓存起来，下次渲染取。
    PluginPanelSpec(plugin_id, panel_id, spec) =>
      (
        apply_plugin_panel_spec(model, plugin_id, panel_id, spec),
        @moui.Effect::none(),
      )
    // 请求某个插件面板的视图：经 Effect::dispatch 在 worker 上跑插件
    // （插件是不受信任的代码，绝不在 UI 线程同步执行）。回执经
    // PluginPanelSpec 回来 → 缓存 → 重绘。
    PluginPanelRequest(plugin_id, panel_id) =>
      (
        model,
        @moui.Effect::dispatch(fn(emit) {
          let request = plugin_view_request(plugin_id, panel_id, "")
          (plugin_bridge.call)(plugin_id, request, fn(result) {
            match result {
              Ok(response) =>
                emit(PluginPanelSpec(plugin_id, panel_id, response))
              Err(_) => emit(Msg::Noop)
            }
          })
        }),
      )
    // 插件加载重试节拍：web 端插件实例化是异步的，首次加载可能看到
    // 空列表——收到节拍就重新查一次（就绪后自然停止）。
    PluginReloadTick =>
      if plugin_bridge.is_available() {
        (
          model,
          @moui.Effect::dispatch(fn(emit) {
            (plugin_bridge.load)(fn(results) { emit(PluginsScanned(results)) })
          }),
        )
      } else {
        (model, @moui.Effect::none())
      }
    // === 插件管理面板 ===
    // 纯状态消息（开/关/选中）在**纯转移链**里处理（见 `update.mbt` 的
    // `update_shell_msgs`）——它们要能被命令面板的 `Apply` 路径接到
    // （`run_studio_command` 的 Apply 分支走 `update_pure`，服务层的臂
    // 接不到 → 消息被静默丢弃 → 命令面板入口点了没反应，实测）。
    //
    // 这里只留**要碰文件系统**的：安装（选目录 + 复制）与卸载（删目录）。
    // 请求安装插件：先弹目录选择框（用户挑一份插件目录）。
    //
    // **本端不支持安装时不弹框**（浏览器没有文件系统）——直接说清楚，
    // 不给一个必然失败的流程。
    PluginInstallRequested(_) =>
      if !plugin_bridge.can_install {
        (
          apply_plugin_manager_notice(
            model, "本端不支持安装插件（浏览器没有文件系统）",
            true,
          ),
          @moui.Effect::none(),
        )
      } else {
        let options = @services.FileDialogOptions::new(
          title=text(translator(model), "app.plugin.manager.pick_source"),
        )
        (
          model,
          services
          .files()
          .pick_directory(options~)
          .effect(map=r => PluginSourcePicked(r)),
        )
      }
    // 源目录选定：取消 = 不报错；失败 = 说清原因；成功 = 发起安装。
    PluginSourcePicked(result) =>
      match result {
        Success(source_dir) => {
          let busy = apply_plugin_manager_busy(model, source_dir)
          (
            busy,
            @moui.Effect::dispatch(fn(emit) {
              (plugin_bridge.install)(source_dir, fn(result) {
                emit(PluginInstalled(result))
              })
            }),
          )
        }
        Failure(error) =>
          (
            apply_plugin_manager_notice(
              model,
              "选择插件目录失败：\{error.message}",
              true,
            ),
            @moui.Effect::none(),
          )
        Cancelled => (model, @moui.Effect::none())
      }
    // 安装回执：写状态 + 重扫（新插件要立刻出现在列表里）。
    PluginInstalled(result) => apply_plugin_installed(model, result)
    // 卸载回执：写状态 + 重扫（被卸的插件要从列表里消失）。
    PluginUninstalled(result) => apply_plugin_uninstalled(model, result)
    // 卸载续行（确认卡放行后）：真正去服务层删目录。
    //
    // **不在 UI 线程做 I/O**（删目录可能很大）——经 Effect::dispatch
    // 走 worker，回执经 PluginUninstalled 回来。
    PluginUninstallRun(plugin_id) =>
      if !plugin_bridge.can_install {
        (
          apply_plugin_manager_notice(
            model, "本端不支持卸载插件（浏览器没有文件系统）",
            true,
          ),
          @moui.Effect::none(),
        )
      } else {
        let busy = apply_plugin_manager_busy(model, plugin_id)
        (
          busy,
          @moui.Effect::dispatch(fn(emit) {
            (plugin_bridge.remove)(plugin_id, fn(result) {
              emit(PluginUninstalled(result))
            })
          }),
        )
      }
    // 插件动作：经 Effect::dispatch 回问插件（插件调用在服务层跑，
    // 不在 update 里同步执行——UI 线程不阻塞，状态只在 update 里变）。
    PluginAction(plugin_id, panel_id, action_id, payload) =>
      (
        model,
        @moui.Effect::dispatch(fn(emit) {
          let request = plugin_action_request(plugin_id, action_id, payload)
          (plugin_bridge.call)(plugin_id, request, fn(result) {
            match result {
              // 回执带 panel_id：插件处理动作后回的是**新视图**，宿主据此
              // 更新对应面板的缓存（否则新视图进不了缓存，界面不重绘）。
              Ok(response) =>
                emit(PluginPanelSpec(plugin_id, panel_id, response))
              Err(_) => emit(Msg::Noop)
            }
          })
        }),
      )
    // 外观切换（G7.4）：翻转 + 持久化;Ref 同步在程序级 update 每条消息后做
    ToggleUiDark =>
      (
        { ..model, ui_dark: !model.ui_dark, },
        services
        .settings()
        .write(UI_DARK_SETTINGS_KEY, if model.ui_dark { "0" } else { "1" })
        .effect(map=_ => Msg::Noop),
      )
    UiDarkLoaded(result) =>
      match result {
        Success(Some("0")) =>
          ({ ..model, ui_dark: false, }, @moui.Effect::none())
        Success(Some("1")) =>
          ({ ..model, ui_dark: true, }, @moui.Effect::none())
        _ => (model, @moui.Effect::none())
      }
    // === 全文搜索（G4 F3）:树缓存按需读文件扫描,双护栏防失控 ===
    SearchRun =>
      match active_project_of(model) {
        None => (model, @moui.Effect::none())
        Some(project) => {
          let query = model.project_state.search_query.trim().to_owned()
          if query == "" {
            (model, @moui.Effect::none())
          } else {
            let options : SearchOptions = {
              match_case: model.project_state.search_match_case,
              use_regex: model.project_state.search_use_regex,
              whole_word: model.project_state.search_whole_word,
            }
            // 正则即时校验：非法模式不发起搜索，提示进通知条
            let invalid = validate_search_pattern(query, options)
            let skip_run = invalid is Some(_)
            // 目标 = 扫描树里的文本文件（.mbt/.md）,来自扫描缓存不重走树
            let targets : Array[String] = []
            for pkg in project.scanned.packages {
              for name in pkg.files {
                let rel = if pkg.rel_path == "" {
                  name
                } else {
                  "\{pkg.rel_path}/\{name}"
                }
                if rel.has_suffix(".mbt") || rel.has_suffix(".md") {
                  targets.push(rel)
                }
              }
            }
            if targets.is_empty() || skip_run {
              let message = match invalid {
                Some(text) => text
                None => ""
              }
              (with_notice(model, message, skip_run), @moui.Effect::none())
            } else {
              (
                { ..model, search_busy: true, },
                @moui.Effect::dispatch(emit => {
                  let _ = project_search_task(
                    services.files(),
                    project.root,
                    targets,
                    query~,
                    options~,
                  ).start(r => emit(SearchFinished(r)))
                }),
              )
            }
          }
        }
      }
    SearchFinished(result) =>
      match result {
        Success(hits) =>
          (
            { ..model, search_hits: hits, search_busy: false, },
            @moui.Effect::none(),
          )
        Failure(_) | Cancelled =>
          ({ ..model, search_busy: false, }, @moui.Effect::none())
      }
    // 全部替换（H6）：已打开的 FileDoc 跳过（缓冲区是真源——直接写盘
    // 会被下次保存覆盖，等于静默丢用户改动）；回执进通知条。
    ReplaceAllRun =>
      match active_project_of(model) {
        None => (model, @moui.Effect::none())
        Some(project) => {
          let query = model.project_state.search_query.trim().to_owned()
          let replacement = model.project_state.search_replace
          if query == "" || replacement == "" {
            (model, @moui.Effect::none())
          } else {
            let options : SearchOptions = {
              match_case: model.project_state.search_match_case,
              use_regex: model.project_state.search_use_regex,
              whole_word: model.project_state.search_whole_word,
            }
            let invalid = validate_search_pattern(query, options)
            let skip_run = invalid is Some(_)
            let targets : Array[String] = []
            for pkg in project.scanned.packages {
              for name in pkg.files {
                let rel = if pkg.rel_path == "" {
                  name
                } else {
                  "\{pkg.rel_path}/\{name}"
                }
                if rel.has_suffix(".mbt") || rel.has_suffix(".md") {
                  targets.push(rel)
                }
              }
            }
            // 已打开的文件文档 = 缓冲区是真源——全部跳过
            let skip_rel : Array[String] = []
            for entry in model.workbench.docs.entries {
              if entry.doc.kind is FileDoc {
                skip_rel.push(entry.doc.resource)
              }
            }
            if targets.is_empty() || skip_run {
              let message = match invalid {
                Some(text) => text
                None => ""
              }
              (with_notice(model, message, skip_run), @moui.Effect::none())
            } else {
              (
                { ..model, search_busy: true, },
                @moui.Effect::dispatch(emit => {
                  let _ = project_replace_task(
                    services.files(),
                    project.root,
                    targets,
                    query~,
                    replacement~,
                    options~,
                    skip_rel~,
                  ).start(r => emit(SearchReplaceFinished(r)))
                }),
              )
            }
          }
        }
      }
    SearchReplaceFinished(result) =>
      match result {
        Success(outcome) => {
          let text = if outcome.replaced_count > 0 {
            "已替换 \{outcome.replaced_count} 处（\{outcome.replaced_files.length()} 个文件）"
          } else {
            "没有可替换的命中"
          }
          let text = if outcome.skipped.length() > 0 {
            text +
            "；已打开的 \{outcome.skipped.length()} 个文件被跳过"
          } else {
            text
          }
          (
            with_notice(model, text, outcome.skipped.length() > 0),
            @moui.Effect::none(),
          )
        }
        Failure(service_error) =>
          (
            with_notice(model, "替换失败：\{service_error.message}", true),
            @moui.Effect::none(),
          )
        Cancelled => ({ ..model, search_busy: false, }, @moui.Effect::none())
      }
    SearchHitClicked(rel) => {
      // 跳转 = 切到代码工作区 + 打开该文件（选中态相同则免重复读——
      // ProjectFileLoaded 的挂载守卫依赖选中态）
      let (next, _) = update_pure(model, SetWorkSpace(WsCode))
      if next.project_state.selected_project_file == Some(rel) {
        (next, @moui.Effect::none())
      } else {
        let (selected, effect) = update_pure(next, SelectProjectFile(rel))
        let read_effect = match tree_abs_path(selected, rel) {
          Some(path) =>
            services
            .files()
            .read_text(path)
            .effect(map=r => ProjectFileLoaded(rel, r))
          None => @moui.Effect::none()
        }
        (selected, @moui.Effect::batch([effect, read_effect]))
      }
    }
    // === 文件 CRUD（G4）：新建 = write;改名 = read→write→delete 三步链 ===
    FileCreateCommit =>
      match tree_root_of(model) {
        None => (model, @moui.Effect::none())
        Some(_root) => {
          let name = model.project_state.file_name_draft
            .trim(chars=" \t")
            .to_owned()
          // 目标目录来自行内入口（VS Code:在哪个文件夹上点新建就建在
          // 哪个文件夹里）。草稿只收文件名,目录由 file_create_dir 携带;
          // 两层都是**树相对**路径，所以直接拼即可。
          let rel = join_rel(model.project_state.file_create_dir, name)
          if !valid_new_file_rel(rel) {
            (
              with_notice(
                model,
                text(translator(model), "app.project.file_name_invalid"),
                true,
              ),
              @moui.Effect::none(),
            )
          } else if project_has_file(model, rel) {
            (
              with_notice(
                model,
                text_with(translator(model), "app.project.file_exists", [
                  ("a", rel),
                ]),
                true,
              ),
              @moui.Effect::none(),
            )
          } else {
            (
              model,
              services
              .files()
              .write_text(join_rel(_root, rel), "")
              .effect(map=r => ProjectFileCreated(rel, r)),
            )
          }
        }
      }
    // 新建文件夹（VS Code 口径）:原生用 @x/fs 直接建目录。
    //
    // 为什么**不走** FileServices/host 协议:host 协议面是零余量的棘轮
    // （`moui/backend` host_contract=268/268）,而目录创建是纯本地能力、
    // 没有对话框/权限语义要对齐。`@x/fs.create_dir` 已是本仓库既有的
    // native 直接 I/O 先例（见 `ensure_studio_dir`）。Web 端该调用会失败,
    // 失败臂如实报错。
    FolderCreateCommit =>
      match tree_root_of(model) {
        None => (model, @moui.Effect::none())
        Some(_root) => {
          let name = model.project_state.file_name_draft
            .trim(chars=" \t")
            .to_owned()
          let rel = join_rel(model.project_state.file_create_dir, name)
          if !valid_new_file_rel(rel) {
            (
              with_notice(
                model,
                text(translator(model), "app.project.file_name_invalid"),
                true,
              ),
              @moui.Effect::none(),
            )
          } else if project_has_dir(model, rel) {
            (
              with_notice(
                model,
                text_with(translator(model), "app.explorer.folder_exists", [
                  ("a", rel),
                ]),
                true,
              ),
              @moui.Effect::none(),
            )
          } else {
            (
              model,
              @moui.Effect::dispatch(emit => {
                // `@x/fs.IOError` 是带 String 载荷的 suberror：取出原文
                // 而不是 `to_string()`（后者在 suberror 上没有方法）。
                let result : Result[Unit, String] = try {
                  @x/fs.create_dir(join_rel(_root, rel))
                  Ok(())
                } catch {
                  @x/fs.IOError(message) => Err(message)
                }
                emit(FolderCreated(rel, Success(result)))
              }),
            )
          }
        }
      }
    FolderCreated(rel, result) =>
      match result {
        Success(Ok(_)) =>
          match active_project_of(model) {
            None =>
              (
                {
                  ..model,
                  project_state: {
                    ..model.project_state,
                    folder_create_open: false,
                    file_name_draft: "",
                  },
                },
                @moui.Effect::none(),
              )
            Some(project) => {
              let created = with_notice(
                {
                  ..model,
                  project_state: {
                    ..model.project_state,
                    folder_create_open: false,
                    file_name_draft: "",
                  },
                },
                text_with(translator(model), "app.explorer.folder_created", [
                  ("a", rel),
                ]),
                false,
              )
              // 重扫刷新文件树（与新文件同一条链:扫描是真源）
              (
                created,
                @project.walk_root_task(services.files(), project.root).effect(map=r => {
                  ProjectScanCompleted(r)
                }),
              )
            }
          }
        Success(Err(message)) =>
          (
            with_notice(
              {
                ..model,
                project_state: {
                  ..model.project_state,
                  folder_create_open: false,
                },
              },
              text_with(translator(model), "app.explorer.folder_failed", [
                ("a", message),
              ]),
              true,
            ),
            @moui.Effect::none(),
          )
        Failure(error) =>
          (
            with_notice(
              {
                ..model,
                project_state: {
                  ..model.project_state,
                  folder_create_open: false,
                },
              },
              error.message,
              true,
            ),
            @moui.Effect::none(),
          )
        Cancelled => (model, @moui.Effect::none())
      }
    ExplorerRefresh =>
      // 刷新 = 重扫活动工程（扫描是真源,与导入同一条链）
      match active_project_of(model) {
        None => (model, @moui.Effect::none())
        Some(project) =>
          (
            model,
            @project.walk_root_task(services.files(), project.root).effect(map=r => {
              ProjectScanCompleted(r)
            }),
          )
      }
    ProjectFileCreated(rel, result) =>
      match result {
        Success(_) =>
          match active_project_of(model) {
            None => (model, @moui.Effect::none())
            Some(project) => {
              // 开空文档 + 重扫刷新文件树
              let (docs, _) = model.workbench.docs.upsert_file(
                @wb.file_document(rel, @code.file_tab_label(rel)),
                @wb.TextBuffer::new(rel, ""),
              )
              let created = with_notice(
                {
                  ..model,
                  workbench: { ..model.workbench, docs, },
                  project_state: {
                    ..model.project_state,
                    file_create_open: false,
                    file_name_draft: "",
                  },
                },
                text_with(translator(model), "app.project.file_created", [
                  ("a", rel),
                ]),
                false,
              )
              (
                created,
                @project.walk_root_task(services.files(), project.root).effect(map=r => {
                  ProjectScanCompleted(r)
                }),
              )
            }
          }
        Failure(error) =>
          (
            with_notice(
              {
                ..model,
                project_state: {
                  ..model.project_state,
                  file_create_open: false,
                },
              },
              error.message,
              true,
            ),
            @moui.Effect::none(),
          )
        Cancelled => (model, @moui.Effect::none())
      }
    FileRenameCommit =>
      match (model.project_state.file_rename_open, tree_root_of(model)) {
        (Some(old), Some(_root)) => {
          // 输入行只收文件名（FileRenameStart 已把草稿裁成最后一段），
          // 这里按**原文件所在目录**拼回 rel——用户改的是名字，不是位置。
          let name = model.project_state.file_name_draft
            .trim(chars=" \t")
            .to_owned()
          let new = join_rel(parent_of(old), name)
          if !valid_new_file_rel(new) {
            (
              with_notice(
                model,
                text(translator(model), "app.project.file_name_invalid"),
                true,
              ),
              @moui.Effect::none(),
            )
          } else if new == old {
            (
              {
                ..model,
                project_state: {
                  ..model.project_state,
                  file_rename_open: None,
                },
              },
              @moui.Effect::none(),
            )
          } else {
            (
              model,
              services
              .files()
              .read_text(join_rel(_root, old))
              .effect(map=r => ProjectRenameRead(old, new, r)),
            )
          }
        }
        _ => (model, @moui.Effect::none())
      }
    ProjectRenameRead(old, new, result) =>
      match result {
        Success(content) =>
          match tree_root_of(model) {
            None => (model, @moui.Effect::none())
            Some(_root) =>
              (
                model,
                services
                .files()
                .write_text(join_rel(_root, new), content)
                .effect(map=r => ProjectRenameWritten(old, new, r)),
              )
          }
        Failure(error) =>
          (
            with_notice(
              {
                ..model,
                project_state: {
                  ..model.project_state,
                  file_rename_open: None,
                },
              },
              error.message,
              true,
            ),
            @moui.Effect::none(),
          )
        Cancelled => (model, @moui.Effect::none())
      }
    ProjectRenameWritten(old, new, result) =>
      match result {
        Success(_) =>
          match tree_root_of(model) {
            None => (model, @moui.Effect::none())
            Some(_root) =>
              (
                model,
                services
                .files()
                .delete_file(join_rel(_root, old))
                .effect(map=r => ProjectRenameDeleted(old, new, r)),
              )
          }
        Failure(error) =>
          // 新文件已写、旧文件残留——半完成如实说话,不静默
          (
            with_notice(
              {
                ..model,
                project_state: {
                  ..model.project_state,
                  file_rename_open: None,
                },
              },
              text_with(translator(model), "app.project.rename_partial", [
                ("a", error.message),
              ]),
              true,
            ),
            @moui.Effect::none(),
          )
        Cancelled => (model, @moui.Effect::none())
      }
    ProjectRenameDeleted(old, new, result) =>
      match result {
        Success(_) => {
          let renamed = {
            ..model,
            workbench: {
              ..model.workbench,
              docs: model.workbench.docs.rename_file(
                old,
                new,
                @code.file_tab_label(new),
              ),
            },
            project_state: {
              ..model.project_state,
              file_rename_open: None,
              file_name_draft: "",
            },
          }
          let noticed = with_notice(
            renamed,
            text_with(translator(model), "app.project.file_renamed", [
              ("a", new),
            ]),
            false,
          )
          match active_project_of(noticed) {
            None => (noticed, @moui.Effect::none())
            Some(project) =>
              (
                noticed,
                @project.walk_root_task(services.files(), project.root).effect(map=r => {
                  ProjectScanCompleted(r)
                }),
              )
          }
        }
        Failure(error) =>
          (
            with_notice(
              {
                ..model,
                project_state: {
                  ..model.project_state,
                  file_rename_open: None,
                },
              },
              text_with(translator(model), "app.project.rename_partial", [
                ("a", error.message),
              ]),
              true,
            ),
            @moui.Effect::none(),
          )
        Cancelled => (model, @moui.Effect::none())
      }
    // 保存全部（G4 多标签）：逐脏 tab 写盘,回执各按 rel 定位落账。
    SaveAllFiles =>
      match tree_root_of(model) {
        None => (model, @moui.Effect::none())
        Some(_root) => {
          let writes : Array[@moui.Effect[Msg]] = []
          for pair in model.workbench.docs.dirty_files() {
            let (rel, draft) = pair
            writes.push(
              services
              .files()
              .write_text(join_rel(_root, rel), draft)
              .effect(map=r => ProjectFileSaveFinished(rel, r)),
            )
          }
          if writes.is_empty() {
            (model, @moui.Effect::none())
          } else {
            (model, @moui.Effect::batch(writes))
          }
        }
      }
    CopyArtifactPath(path) =>
      (
        model,
        services
        .clipboard()
        .write_text(path)
        .effect(map=r => ArtifactActionDone(ArtifactCopy, r)),
      )
    // 时间线消息复制（对白转录）：同一条剪贴板通道，回执文案区分来源。
    CopyAiMessage(seq) =>
      match card_text_by_seq(model, seq) {
        Some(body) =>
          (
            model,
            services
            .clipboard()
            .write_text(body)
            .effect(map=r => ArtifactActionDone(ArtifactAiCopy, r)),
          )
        None => (model, @moui.Effect::none())
      }
    // **块级复制**（目标图右栏代码块的复制钮）：只拷这一块代码，不带走
    // 卡里的叙述文字。走同一条剪贴板通道，回执文案区分来源。
    CopyAiCodeBlock(seq, index) =>
      match card_code_text_by_index(model, seq, index) {
        Some(code) =>
          (
            model,
            services
            .clipboard()
            .write_text(code)
            .effect(map=r => ArtifactActionDone(ArtifactAiCodeCopy, r)),
          )
        None => (model, @moui.Effect::none())
      }
    // 在文件夹中打开：把产物**所在目录**交给系统文件管理器。
    //
    // 为什么传目录而不是文件：`file:///…/app` 这类 URL 在 macOS 上会按
    // 默认关联程序「打开」它（.mbt 没有关联时会弹选择器或什么都不做），
    // 而目录 URL 会被 Finder 直接打开——这正是「在文件夹中查看产物」
    // 要的效果，且不需要任何新的平台能力（`UrlServices` 已在三端接好）。
    RevealArtifact(path) =>
      (
        model,
        services
        .urls()
        .open(folder_url_of(path))
        .effect(map=r => ArtifactActionDone(ArtifactReveal, r)),
      )
    ArtifactActionDone(what, result) =>
      // 反馈走 toast（`with_notice` 同一通道）：成功/失败都必须可见——
      // 静默失败会让用户以为「复制了」。
      match result {
        Success(_) =>
          (
            push_toast(
              model,
              text(translator(model), artifact_done_key(what)),
              false,
            ),
            @moui.Effect::none(),
          )
        Failure(error) =>
          (push_toast(model, error.message, true), @moui.Effect::none())
        Cancelled => (model, @moui.Effect::none())
      }
    SaveRequested => {
      let options = @services.FileDialogOptions::new(
        title=text(translator(model), "app.dialog.save"),
        filters=["json"],
        default_name=Some("project.studio.json"),
      )
      (
        model,
        services.files().save_file(options~).effect(map=r => SavePathPicked(r)),
      )
    }
    SavePathPicked(result) =>
      match result {
        Success(path) =>
          // 选中路径本身不是要给用户看的事实（完成/失败马上会说话），
          // 不写 notice 不弹 toast，直接落盘。
          (
            model,
            services
            .files()
            .write_text(path, @codec.encode_program(model.program))
            .effect(map=r => SaveCompleted(r)),
          )
        Failure(error) =>
          (with_notice(model, error.message, true), @moui.Effect::none())
        Cancelled => (model, @moui.Effect::none())
      }
    SaveCompleted(result) =>
      match result {
        Success(_) =>
          (
            // 保存成功：基线对齐当前程序，脏标记由 program() 的集中
            // 包装按 saved_encoding 自动清除。
            with_notice(
              { ..model, saved_encoding: @codec.encode_program(model.program), },
              text(translator(model), "app.status.saved"),
              false,
            ),
            @moui.Effect::none(),
          )
        Failure(error) =>
          (with_notice(model, error.message, true), @moui.Effect::none())
        Cancelled => (model, @moui.Effect::none())
      }
    OpenRequested => {
      let options = @services.FileDialogOptions::new(
        title=text(translator(model), "app.dialog.open"),
        filters=["json"],
      )
      (
        model,
        services.files().open_file(options~).effect(map=r => OpenPathPicked(r)),
      )
    }
    OpenPathPicked(result) =>
      match result {
        Success(path) =>
          // 记下旧文件所在目录（M6③）：迁移器把 form.mbt/handlers.mbt
          // 写到这里，一次性完成格式转换。
          (
            { ..model, pending_open_dir: Some(@proj.dirname_of(path)), },
            services
            .files()
            .read_text(path)
            .effect(map=r => OpenReadCompleted(r)),
          )
        Failure(error) =>
          (with_notice(model, error.message, true), @moui.Effect::none())
        Cancelled => (model, @moui.Effect::none())
      }
    OpenReadCompleted(result) =>
      match result {
        // M6③：打开 .studio.json = 一次性迁移；解码失败结构化报错（携带 codec 原因），不再笼统「打开失败」。
        Success(source) => {
          let dir = model.pending_open_dir.unwrap_or(".")
          match @proj.migrate_studio_source(dir, source) {
            Ok(outcome) => {
              let program = outcome.program
              let next = {
                ..model,
                program,
                pending: None,
                // 新程序 = 新 AI 上下文：会话切片重置（旧语义即清草稿/历史）
                ai_sessions: @ai.AiSessions::new(),
                prompt_error: "",
                explanation: "",
                ai_busy: false,
                selected_block: -1,
                block_draft: "",
                drag: None,
                block_drag: None,
                run: None,
                mode: ModeDesign,
                runtime_values: @studio_lang.initial_values(program),
                runtime_texts: @studio_lang.initial_texts(program),
                runtime_rows: @studio_lang.initial_rows(program),
                runtime_selections: Map([], capacity=4),
                undo_stack: [],
                redo_stack: [],
                // 打开成功：基线对齐新程序（脏标记随之清除）
                saved_encoding: @codec.encode_program(program),
                selected_control: first_control_name(program.controls),
                selected_handler: first_handler_key(program.handlers),
              }
              // 迁移器落盘（M1 事件化）：发出代码工程写盘事件，目录取
              // pending_open_dir（旧 .studio.json 所在目录，发出点消费清位）
              let next = emit_code_project_write(next)
              (
                with_notice(
                  sync_code_draft(next),
                  text(translator(model), "app.status.opened"),
                  false,
                ),
                @moui.Effect::none(),
              )
            }
            Err(message) =>
              (with_notice(model, message, true), @moui.Effect::none())
          }
        }
        Failure(error) =>
          (with_notice(model, error.message, true), @moui.Effect::none())
        Cancelled => (model, @moui.Effect::none())
      }
    // === 工程工作台（M0）：导入 MoonBit 工程 ===
    // 与 Open 同构的三段链。walk 任务的域级失败（目录不是 MoonBit 模块、
    // 超限）在任务值里是 Err(...)，基础设施失败才是 Failure——两种都要
    // 说话，但文案口径不同：前者是「选错了目录」，后者是「扫描坏了」。
    ImportProjectRequested => {
      let options = @services.FileDialogOptions::new(
        title=text(translator(model), "app.dialog.import_project"),
      )
      (
        model,
        services
        .files()
        .pick_directory(options~)
        .effect(map=r => ProjectRootPicked(r)),
      )
    }
    ProjectRootPicked(result) =>
      match result {
        Success(root) =>
          // G7.2 性能修复：扫描在 worker 协程中用 @x/fs 直接 I/O 跑
          //（不走 ServiceTask 回调链——大项目 UI 冻结的根因），UI 线程
          // 零阻塞；进度/完成经 emit 直发 Msg（与 provider worker 同款）。
          (
            model,
            @moui.Effect::dispatch(emit => {
              let result = direct_scan(root, on_progress=p => {
                emit(ProjectScanProgress(p))
              })
              match result {
                Ok(output) => emit(ProjectScanCompleted(Success(Ok(output))))
                Err(message) =>
                  emit(ProjectScanCompleted(Success(Err(message))))
              }
            }),
          )
        Failure(error) =>
          (with_notice(model, error.message, true), @moui.Effect::none())
        Cancelled => (model, @moui.Effect::none())
      }
    ProjectScanCompleted(result) =>
      match result {
        Success(Ok(output)) =>
          match output {
            Single(source) =>
              import_single_source(model, services.files(), source)
            Workspace(scan) => import_workspace_scan(model, scan)
          }
        Success(Err(msg)) =>
          (with_notice(model, msg, true), @moui.Effect::none())
        Failure(error) =>
          (with_notice(model, error.message, true), @moui.Effect::none())
        Cancelled => (model, @moui.Effect::none())
      }
    // === 新建工程（folder projects）：选目录 → 骨架落盘 → 注册激活 ===
    // 入口（空舞台按钮 / 命令面板）发 NewProjectRequested；脏程序先经
    // CkNewProject 确认（续行置 new_project_confirmed 一次性放行标记）。
    // 链条实现见 new_project.mbt（行数预算：app.mbt 只留分发）。
    NewProjectRequested(index) => new_project_requested(model, index, services)
    NewProjectRootPicked(result) =>
      new_project_root_picked(model, result, services)
    NewProjectQueueResult(result) =>
      new_project_queue_result(model, result, services)
    // 激活工程：纯转移照走 update_pure；带 IR 快照的工程异步读取恢复
    // （folder projects 的「重开继续编辑」）；回执处理见 new_project.mbt。
    ProjectOp(SetActiveProject(index)) =>
      activate_project_with_restore(model, index, services)
    ProjectProgramLoaded(result) => project_program_loaded(model, result)
    SnapshotWriteSaved(result) =>
      match result {
        Failure(error) =>
          (push_toast(model, error.message, true), @moui.Effect::none())
        Success(_) | Cancelled => (model, @moui.Effect::none())
      }
    // 工程记录存储(G2 W3):boot 读取 → 静默重扫 → 静默合并;坏文件才说话。
    ProjectsStoreLoaded(result) =>
      match result {
        Success(payload) =>
          match decode_project_store(payload) {
            Ok(store) =>
              if store.projects.is_empty() {
                (model, @moui.Effect::none())
              } else {
                let welcomed = with_notice(
                  model,
                  text_with(translator(model), "app.project.restored", [
                    ("n", store.projects.length().to_string()),
                  ]),
                  false,
                )
                ignore(welcomed)
                // **有工作区根就整棵重扫**:`walk_root_task` 会走 moon.work
                // 分支、带回 root_dirs 与全部成员——工作区树因此被完整重建
                // （中间目录 `examples/` 与根文件都在,嵌套层级也还原）。
                //
                // 只逐成员重扫会把工作区根丢掉:成员退化成互不相干的顶层行、
                // 每行显示完整 module_name（`examples/counter`）,`examples/`
                // 那层中间目录消失——用户实测反馈的正是这个形态。
                let roots : Array[String] = if store.workspace_root != "" {
                  [store.workspace_root]
                } else {
                  let out : Array[String] = []
                  for entry in store.projects {
                    let (root, _name) = entry
                    out.push(root)
                  }
                  out
                }
                // 逐 root 起静默重扫;回执走 ProjectRestoreScanCompleted
                (
                  {
                    ..welcomed,
                    projects_restore_pending: roots.length(),
                    restore_active_root: store.active_root,
                  },
                  @moui.Effect::dispatch(emit => {
                    for root in roots {
                      let _ = @project.walk_root_task(services.files(), root).start(r => {
                          emit(ProjectRestoreScanCompleted(r))
                        },
                      )
                    }
                  }),
                )
              }
            Err(message) =>
              (with_notice(model, message, true), @moui.Effect::none())
          }
        // 文件不存在(首跑常态)= 不声不响
        Failure(_) | Cancelled => (model, @moui.Effect::none())
      }
    ProjectRestoreScanCompleted(result) =>
      // 静默合并:成功即 upsert(无通知无 harness——通知噪音与写盘都省);
      // 失败成员丢弃(工程在盘上,重新导入即可)。pending 在所有臂递减,
      // 归零时按存储的 active_root 落位选中。
      match result {
        Success(Ok(Single(source))) => {
          let pending = model.projects_restore_pending - 1
          match project_record_from_source(source) {
            Ok(record) => {
              let (projects, _index) = upsert_project(
                model.project_state.projects,
                record,
              )
              let next = {
                ..model,
                projects_restore_pending: pending,
                project_state: { ..model.project_state, projects, },
              }
              if pending == 0 {
                (finish_restore_active(next), @moui.Effect::none())
              } else {
                (next, @moui.Effect::none())
              }
            }
            Err(_) =>
              (
                { ..model, projects_restore_pending: pending, },
                @moui.Effect::none(),
              )
          }
        }
        Success(Ok(Workspace(scan))) => {
          // **工作区整棵重建**:早先这一臂是 `Workspace(_) => 静默递减`,
          // 于是重启后工作区根永远恢复不出来——成员只剩存储里的平铺列表,
          // 渲染成互不相干的顶层行（每行完整 module_name）。现在走与导入
          // 同一条链（`import_workspace_scan` 会建 workspace_root 记录）。
          let pending = model.projects_restore_pending - 1
          // 静默:不弹通知、不写预览 harness（`import_workspace_scan` 里
          // 的 with_notice 用一条静默改写的消息抵掉）
          let (imported, _effect) = import_workspace_scan(
            model,
            scan,
            silent=true,
          )
          let next = { ..imported, projects_restore_pending: pending, }
          if pending == 0 {
            (finish_restore_active(next), @moui.Effect::none())
          } else {
            (next, @moui.Effect::none())
          }
        }
        Success(Err(_)) | Failure(_) | Cancelled =>
          // 扫不动的成员丢弃（工程在盘上,重新导入即可）;pending 照常递减
          (
            {
              ..model,
              projects_restore_pending: model.projects_restore_pending - 1,
            },
            @moui.Effect::none(),
          )
      }
    // 删除工程文件(确认流续行,M0-6b):磁盘删除 → 回执后重扫工程
    // (复用导入链,upsert 原位替换刷新文件树)。
    ProjectFileDeleteRun(rel) =>
      match tree_root_of(model) {
        None => (model, @moui.Effect::none())
        Some(_root) =>
          (
            model,
            services
            .files()
            .delete_file(join_rel(_root, rel))
            .effect(map=r => ProjectFileDeleted(rel, r)),
          )
      }
    ProjectFileDeleted(rel, result) =>
      match result {
        Success(_) =>
          match active_project_of(model) {
            None => (model, @moui.Effect::none())
            Some(project) => {
              // 打开中的文档一并关闭（文件已不存在;删除本身走确认流,
              // 这里不再对脏文档二次打扰）
              let model = {
                ..model,
                workbench: {
                  ..model.workbench,
                  docs: model.workbench.docs.close_file(rel),
                },
              }
              (
                with_notice(
                  model,
                  text_with(translator(model), "app.project.file_deleted", [
                    ("a", rel),
                  ]),
                  false,
                ),
                @project.walk_root_task(services.files(), project.root).effect(map=r => {
                  ProjectScanCompleted(r)
                }),
              )
            }
          }
        Failure(error) =>
          (with_notice(model, error.message, true), @moui.Effect::none())
        Cancelled => (model, @moui.Effect::none())
      }
    // 构建服务(M0-7):kind 分发。StudioCompile 回路由既有编译轨
    // (CompileRun,五阶段管线),其余 kind 经注入的 build_submit 走
    // build_native 的单命令执行。门:工具链能力与编译轨同口径。
    ProjectBuildRun(kind) => {
      let gate = if !model.compile_track_available {
        Some(text(translator(model), "app.track.unavailable_web"))
      } else if model.build_busy {
        Some(text(translator(model), "app.project.build_busy"))
      } else {
        None
      }
      match gate {
        Some(message) =>
          (with_notice(model, message, true), @moui.Effect::none())
        None =>
          match active_project_of(model) {
            None =>
              (
                with_notice(
                  model,
                  text(translator(model), "app.project.no_project"),
                  true,
                ),
                @moui.Effect::none(),
              )
            Some(project) => {
              let entry_rel = build_entry_rel(kind, project)
              if entry_rel == "" {
                (
                  with_notice(
                    model,
                    text(translator(model), "app.project.no_entry"),
                    true,
                  ),
                  @moui.Effect::none(),
                )
              } else {
                // 过门即发构建事件（M1 事件化）：busy 置位防重复排队，
                // 派发给注入的 build_submit 由组合根监听器承担
                model.outbox.push(EvBuildSubmit(kind, project.root, entry_rel))
                ({ ..model, build_busy: true, }, @moui.Effect::none())
              }
            }
          }
      }
    }
    ProjectBuildFinished(kind, result) =>
      match result {
        Ok(report) => {
          // 诊断落 last_build,由 Problems 汇流渲染;busy 复位
          let cleared = {
            ..model,
            last_build: Some(report),
            build_busy: false,
          }
          // FramePreview 成功(M1-2):解析哨兵协议 → 可重放帧
          let with_frame = if kind is BkFramePreview && report.ok {
            match @run.parse_preview_frame(report.output) {
              Ok(frame) => { ..cleared, preview_frame: Some(frame), }
              Err(message) =>
                return (
                  with_notice(cleared, message, true),
                  @moui.Effect::none(),
                )
            }
          } else {
            cleared
          }
          // WebPreview 成功(M2-2):设静态服务目录 + 组预览 URL。
          // webview 命令改事件驱动(M1):URL 变化(含首次)发 navigate,
          // 同 URL 重建发 reload——由组合根监听器经 PreviewNavigate/
          // PreviewReload 消息派发,不再 diff build_seq。
          let with_web = if kind is BkWebPreview && report.ok {
            (preview_web_controls().set_directory)(report.web_root)
            let url = "http://127.0.0.1:\{preview_web_controls().port}/\{report.web_index_rel}"
            let next = {
              ..with_frame,
              preview_web_url: Some(url),
              preview_web_opened: true,
              run_ui: { ..with_frame.run_ui, web_preview: true, },
              workspace: WsPreview,
            }
            match model.preview_web_url {
              Some(old) if old == url => next.outbox.push(EvPreviewWebReload)
              _ => next.outbox.push(EvPreviewWebNavigate(url))
            }
            next
          } else {
            with_frame
          }
          // RunNative 成功(M3):产物落盘 → **自动脱离启动**(独立窗口,
          // Studio 退出不带走它——复用产物启动通道,零新执行路径)
          // G7.2 诊断：构建失败时把 moon 输出落 Console（用户能看到
          // 具体的编译错误而不是只有「构建失败」toast）
          let with_log = if !report.ok && report.output != "" {
            log_line(with_web, LogLevel::LogError, report.output)
          } else {
            with_web
          }
          if kind is BkRunNative && report.ok && report.artifact_path != "" {
            (
              with_log,
              @moui.Effect::batch([
                @moui.Effect::dispatch(emit => {
                  emit(RunArtifact(report.artifact_path))
                }),
              ]),
            )
          } else {
            (
              with_notice(
                with_log,
                if report.ok {
                  text_with(translator(model), "app.project.build_ok", [
                    ("a", kind.tag()),
                  ])
                } else {
                  text_with(translator(model), "app.project.build_failed", [
                    ("a", kind.tag()),
                  ])
                },
                !report.ok,
              ),
              @moui.Effect::none(),
            )
          }
        }
        Err(message) =>
          (
            with_notice({ ..model, build_busy: false, }, message, true),
            @moui.Effect::none(),
          )
      }
    // 预览 harness 落盘回执(M1):成功推进游标;全部写完 = 预览就绪;
    // 失败(典型:web 端无写盘)显式声明并放弃本轮落盘。
    PreviewFileWritten(result) =>
      match (model.preview_write, result) {
        (None, _) => (model, @moui.Effect::none())
        (Some(_), Cancelled) =>
          ({ ..model, preview_write: None, }, @moui.Effect::none())
        (Some(_), Failure(error)) =>
          (
            with_notice(
              { ..model, preview_write: None, },
              text_with(translator(model), "app.project.preview_failed", [
                ("a", error.message),
              ]),
              true,
            ),
            @moui.Effect::none(),
          )
        (Some(state), Success(_)) => {
          let advanced = { ..state, done: state.done + 1, }
          match preview_write_current(advanced) {
            None =>
              (
                with_notice(
                  { ..model, preview_write: None, },
                  text(translator(model), "app.project.preview_ready"),
                  false,
                ),
                @moui.Effect::none(),
              )
            Some((path, content)) =>
              (
                { ..model, preview_write: Some(advanced), },
                services
                .files()
                .write_text(path, content)
                .effect(map=r => PreviewFileWritten(r)),
              )
          }
        }
      }
    // 字面量属性补丁(M1-3):读程序包源文件 → 定位字面量 → 转义回写 →
    // 成功后**自动走 BkFramePreview 重建**(点标题改文本 → 重建出新帧)。
    SemanticLabelCommit =>
      match semantic_commit_request(model) {
        None => (model, @moui.Effect::none())
        Some(Err(message)) =>
          (with_notice(model, message, true), @moui.Effect::none())
        Some(Ok(request)) =>
          (
            model,
            @run.semantic_label_patch_task(services.files(), request).effect(map=r => {
              match r {
                @services.Success(result) => SemanticPatchFinished(result)
                @services.Failure(error) =>
                  SemanticPatchFinished(Err(error.message))
                @services.Cancelled => SemanticPatchFinished(Err("已取消"))
              }
            }),
          )
      }
    SemanticPatchFinished(result) =>
      match result {
        Ok(path) =>
          // 补丁成功:通知 + **自动重建预览**(点标题改文本 → 重建出新帧)
          (
            with_notice(
              model,
              text_with(translator(model), "app.project.label_patched", [
                ("a", path),
              ]),
              false,
            ),
            @moui.Effect::dispatch(emit => emit(ProjectBuildRun(BkFramePreview))),
          )
        Err(message) =>
          (with_notice(model, message, true), @moui.Effect::none())
      }
    // 表单设计器(M4-2):form.mbt 加载/编辑/保存链。
    FormDesignOpen =>
      match (active_project_of(model), form_design_rel_of(model)) {
        (Some(project), Some(form_rel)) =>
          (
            model,
            form_design_load_task(services.files(), project.root, form_rel).effect(map=r => {
                FormDesignLoaded(r)
              },
            ),
          )
        _ => (model, @moui.Effect::none())
      }
    FormDesignLoaded(result) =>
      match result {
        Success(source) =>
          match @form_designer.parse_form(source) {
            Err(message) =>
              (with_notice(model, message, true), @moui.Effect::none())
            Ok(parsed) => {
              let project = match active_project_of(model) {
                Some(project) => project
                None => return (model, @moui.Effect::none())
              }
              let form_rel = match form_design_rel_of(model) {
                Some(rel) => rel
                None => return (model, @moui.Effect::none())
              }
              (
                {
                  ..model,
                  form_designer: Some(FormDesignerSession::{
                    root: project.root,
                    form_rel,
                    source,
                    parsed,
                  }),
                },
                @moui.Effect::none(),
              )
            }
          }
        Failure(error) =>
          (with_notice(model, error.message, true), @moui.Effect::none())
        Cancelled => (model, @moui.Effect::none())
      }
    FormDesignDragEnd(index, dx, dy) =>
      match model.form_designer {
        None => (model, @moui.Effect::none())
        Some(session) => {
          let (next_session, changed) = form_design_apply_move(
            session, index, dx, dy,
          )
          if changed {
            form_design_write_effect(model, next_session, services.files())
          } else {
            (model, @moui.Effect::none())
          }
        }
      }
    FormDesignResizeEnd(index, dw, dh) =>
      match model.form_designer {
        None => (model, @moui.Effect::none())
        Some(session) => {
          let (next_session, changed) = form_design_apply_resize(
            session, index, dw, dh,
          )
          if changed {
            form_design_write_effect(model, next_session, services.files())
          } else {
            (model, @moui.Effect::none())
          }
        }
      }
    FormDesignSaved(result) =>
      match result {
        Success(_) =>
          // 三模式联动（M4）：拖拽/缩放保存 → span 补丁写回 form.mbt →
          // **自动重建预览**——模式一重放新帧；模式二经 build_seq 变化
          // 触发 webview reload（preview_web_effect 的 rebuilt 分支）。
          (
            with_notice(
              model,
              text(translator(model), "app.project.external_reloaded"),
              false,
            ),
            @moui.Effect::dispatch(emit => emit(ProjectBuildRun(BkFramePreview))),
          )
        Failure(error) =>
          (with_notice(model, error.message, true), @moui.Effect::none())
        Cancelled => (model, @moui.Effect::none())
      }
    // 外部改动重载（M8）：手动刷新入口 → 读 form.mbt → 回执比对。
    // 设计器会话未打开时静默（刷新芯片只在会话存在时显示）。
    FormDesignExternalCheck =>
      match model.form_designer {
        None => (model, @moui.Effect::none())
        Some(session) =>
          (
            model,
            services
            .files()
            .read_text("\{session.root}/\{session.form_rel}")
            .effect(map=r => FormDesignExternalChecked(r)),
          )
      }
    FormDesignExternalChecked(result) =>
      match (model.form_designer, result) {
        (Some(session), Success(new_source)) =>
          if new_source == session.source {
            (model, @moui.Effect::none())
          } else {
            match @form_designer.parse_form(new_source) {
              Err(message) =>
                (
                  with_notice(
                    model,
                    text_with(
                      translator(model),
                      "app.project.external_parse_error",
                      [("a", message)],
                    ),
                    true,
                  ),
                  @moui.Effect::none(),
                )
              Ok(parsed) =>
                (
                  with_notice(
                    {
                      ..model,
                      form_designer: Some({
                        ..session,
                        source: new_source,
                        parsed,
                      }),
                    },
                    text(translator(model), "app.project.external_reloaded"),
                    false,
                  ),
                  @moui.Effect::none(),
                )
            }
          }
        // 无会话时静默忽略外部读取结果
        (None, Success(_)) => (model, @moui.Effect::none())
        (_, Failure(error)) =>
          (with_notice(model, error.message, true), @moui.Effect::none())
        (_, Cancelled) => (model, @moui.Effect::none())
      }
    // 代码工程骨架落盘回执（M6①）：两份文件各回一条，成功给一条
    // 静默 notice（重渲自动生效），失败如实说话。
    CodeProjectSaved(result) =>
      match result {
        Success(_) => (model, @moui.Effect::none())
        Failure(error) =>
          (with_notice(model, error.message, true), @moui.Effect::none())
        Cancelled => (model, @moui.Effect::none())
      }
    // 导出独立应用：native 有系统目录选择 + 逐文件写盘    // 导出独立应用：native 有系统目录选择 + 逐文件写盘    // 导出独立应用：native 有系统目录选择 + 逐文件写盘；Web 端的目录
    // 「选择」返回的是文件名列表而非可写路径，25 个文件全部写不进去——
    // 与编译轨同一口径：**不可达就显式声明**，不弹一个必然失败的目录框。
    ExportRequested =>
      if !model.export_available {
        (
          with_notice(
            model,
            text(translator(model), "app.export.unavailable_web"),
            true,
          ),
          @moui.Effect::none(),
        )
      } else {
        let options = @services.FileDialogOptions::new(
          title=text(translator(model), "app.dialog.export"),
          filters=[],
        )
        (
          model,
          services
          .files()
          .pick_directory(options~)
          .effect(map=r => ExportDirPicked(r)),
        )
      }
    ExportDirPicked(result) =>
      match result {
        Success(dir) => {
          let bundle = bundle_files(
            @codec.encode_program(model.program),
            sanitize_export_name(model),
          )
          let effects : Array[@moui.Effect[Msg]] = []
          for pair in bundle {
            let path = "\{dir}/\{pair.0}"
            effects.push(
              services
              .files()
              .write_text(path, pair.1)
              .effect(map=r => ExportFileWritten(r)),
            )
          }
          // 中间态直写字段（目录回显），**不走 with_notice**——每个文件
          // 完成时都会回到 ExportFileWritten，真正的「已导出/失败」在
          // 那里 toast 一次；这里再弹就是 25 条同样的 toast。
          (
            {
              ..model,
              notice: path_hint(dir, bundle),
              export_pending: bundle.length(),
            },
            @moui.Effect::batch(effects),
          )
        }
        Failure(error) =>
          (with_notice(model, error.message, true), @moui.Effect::none())
        Cancelled => (model, @moui.Effect::none())
      }
    ExportFileWritten(result) =>
      match result {
        Success(_) => {
          // bundle 有几十个文件，全部落盘才说「已导出」——逐文件报成功
          // 会把一次导出说成 25 次。
          let remaining = model.export_pending - 1
          if remaining <= 0 {
            (
              with_notice(
                { ..model, export_pending: 0, },
                text(translator(model), "app.status.exported"),
                false,
              ),
              @moui.Effect::none(),
            )
          } else {
            ({ ..model, export_pending: remaining, }, @moui.Effect::none())
          }
        }
        Failure(error) =>
          (
            with_notice({ ..model, export_pending: 0, }, error.message, true),
            @moui.Effect::none(),
          )
        Cancelled => (model, @moui.Effect::none())
      }
    // 草稿恢复：上次会话的自动保存内容。基线仍是初始样例，集中包装会把
    // dirty 置真，提示用户保存一份正式文件。
    DraftLoaded(result) =>
      match result {
        Success(Some(source)) =>
          match @codec.decode_program(source) {
            Ok(program) => {
              let next = {
                ..model,
                program,
                pending: None,
                run: None,
                drag: None,
                block_drag: None,
                selected_block: -1,
                block_draft: "",
                runtime_values: @studio_lang.initial_values(program),
                runtime_texts: @studio_lang.initial_texts(program),
                runtime_rows: @studio_lang.initial_rows(program),
                runtime_selections: Map([], capacity=4),
                selected_control: first_control_name(program.controls),
                selected_handler: first_handler_key(program.handlers),
              }
              (sync_code_draft(next), @moui.Effect::none())
            }
            Err(_) => (model, @moui.Effect::none())
          }
        _ => (model, @moui.Effect::none())
      }
    _ => update_pure(model, msg)
  }
}

///|
/// 导出目录名：窗口标题净化（小写 ASCII + 连字符，首尾去连字符）。
fn sanitize_export_name(model : Model) -> String {
  let chars : Array[Char] = []
  let mut last_was_dash = false
  for c in model.program.window.title {
    let code = c.to_int()
    if (code >= 0x61 && code <= 0x7A) || (code >= 0x30 && code <= 0x39) {
      chars.push(c)
      last_was_dash = false
    } else if code >= 0x41 && code <= 0x5A {
      chars.push((code + 0x20).unsafe_to_char())
      last_was_dash = false
    } else if chars.length() > 0 && !last_was_dash {
      chars.push('-')
      last_was_dash = true
    }
  }
  let mut begin = 0
  let mut finish = chars.length()
  while begin < finish && chars[begin] == '-' {
    begin = begin + 1
  }
  while finish > begin && chars[finish - 1] == '-' {
    finish = finish - 1
  }
  let buf = StringBuilder()
  let mut i = begin
  while i < finish {
    buf.write_char(chars[i])
    i = i + 1
  }
  let name = buf.to_string()
  if name == "" {
    "studio-app"
  } else {
    name
  }
}

///|
/// 导出 bundle 文件清单（services/export 的薄封装）。
pub fn bundle_files(
  program_json : String,
  name : String,
) -> Array[(String, String)] {
  @export.export_bundle(program_json, name)
}

///|
fn path_hint(dir : String, bundle : Array[(String, String)]) -> String {
  "\{dir}（\{bundle.length()} 个文件）"
}

///|
/// 产物路径 → 其**所在目录**的 `file://` URL（「在文件夹中打开」用）。
///
/// 传目录而不是文件：文件 URL 会被系统按关联程序「打开」，而目录 URL
/// 由文件管理器直接打开——用户点「在文件夹中打开」要的是定位，不是执行。
///
/// 路径按 URL 规则转义（空格 → `%20` 等）。不做转义的话，TMPDIR 里带
/// 空格的用户名会让 `NSURL` 解析失败，按钮点了没反应。
pub fn folder_url_of(path : String) -> String {
  let dir = match path.rev_find("/") {
    Some(index) => if index == 0 { "/" } else { path[:index].to_owned() }
    None => path
  }
  "file://" + percent_encode_path(dir)
}

///|
/// 文件路径 → URL 路径段转义：保留 `/` 与 URL 非保留字符，其余百分号编码。
///
/// 按 **UTF-8 字节**编码：直接对 `Char` 编码会把非 ASCII 字符的码点当字节
/// 写进 URL（`中` → `%4E2D` 而不是 `%E4%B8%AD`），`NSURL` 解析出来的路径
/// 与磁盘上的目录对不上——用户名或目录名带中文时「在文件夹中打开」会失败。
/// 这里手写 UTF-8 展开，避免为一个转义函数给 app 包引入新的依赖。
fn percent_encode_path(path : String) -> String {
  let buf = StringBuilder()
  let hex = "0123456789ABCDEF"
  for c in path {
    let value = c.to_int()
    // 非保留字符与 `/` 原样保留
    let unreserved = (value >= 0x41 && value <= 0x5A) ||
      (value >= 0x61 && value <= 0x7A) ||
      (value >= 0x30 && value <= 0x39) ||
      value == 0x2D ||
      value == 0x2E ||
      value == 0x5F ||
      value == 0x7E ||
      value == 0x2F
    if unreserved {
      buf.write_char(c)
    } else {
      for byte in utf8_bytes(value) {
        buf.write_char('%')
        buf.write_char(hex[(byte >> 4) & 0xF].unsafe_to_char())
        buf.write_char(hex[byte & 0xF].unsafe_to_char())
      }
    }
  }
  buf.to_string()
}

///|
/// 码点 → UTF-8 字节序列（1–4 字节），逐字节百分号编码用。
fn utf8_bytes(code : Int32) -> Array[Int32] {
  if code < 0x80 {
    [code]
  } else if code < 0x800 {
    [0xC0 | (code >> 6), 0x80 | (code & 0x3F)]
  } else if code < 0x10000 {
    [0xE0 | (code >> 12), 0x80 | ((code >> 6) & 0x3F), 0x80 | (code & 0x3F)]
  } else {
    [
      0xF0 | (code >> 18),
      0x80 | ((code >> 12) & 0x3F),
      0x80 | ((code >> 6) & 0x3F),
      0x80 | (code & 0x3F),
    ]
  }
}

///|
/// 设置读取结果 → 语言 tag（无值/失败 = 空串 → 回退中文）。
fn language_tag_of(result : @services.ServiceTaskResult[String?]) -> String {
  match result {
    Success(tag) =>
      match tag {
        Some(text) => text
        None => ""
      }
    _ => ""
  }
}

///|
/// 运行推进的计时器订阅：仅运行中激活。
fn run_subscription(
  model : Model,
  timer : @services.TimerSource?,
  wall_clock : (() -> StudioClock)?,
) -> @moui.Subscription[Msg] {
  // 虚拟时钟（切片 G）：窗体定时器开启且运行中时，用帧时间把每秒一帧
  // 标成 TimerTick——设计态订阅不活跃，时钟不走，这就是「虚拟」。
  let interpret_live = match model.run {
    Some(run) => run.state.status is @studio_lang.Running
    None => false
  }
  let compiled_live = model.compiled_run is Some(_) &&
    model.program.window.timer_interval > 0 &&
    app_running(model)
  // 定时器开着且编译轨活时，解释轨的 30ms 订阅也要标出秒帧——
  // 虚拟时钟在两轨上的步进口径一致。
  let timer_on = model.program.window.timer_interval > 0 && app_running(model)
  // toast 老化订阅：只要有 toast 在屏上，每秒发一次 ToastTick。
  // 与运行订阅 batch 合并——运行中 toast 也会照常过期。
  let toast_subscription = match (timer, model.toasts.length() > 0) {
    (Some(source), true) =>
      source.subscription(interval_ms=1000.0, map=_frame => ToastTick)
    _ => @moui.Subscription::none()
  }
  let run_subscription_plan = match timer {
    Some(source) =>
      if interpret_live {
        if timer_on {
          source.subscription(interval_ms=30.0, map=frame => {
            if frame.time_ms % 1000.0 < 30.0 {
              TimerTick
            } else {
              RunTick
            }
          })
        } else {
          source.subscription(interval_ms=30.0, map=_frame => RunTick)
        }
      } else if compiled_live {
        source.subscription(interval_ms=1000.0, map=_frame => TimerTick)
      } else {
        @moui.Subscription::none()
      }
    None => @moui.Subscription::none()
  }
  // 墙钟订阅（对白转录）：组合根注入了 wall_clock 且在 AI 模式时每秒重取
  // 一次——时间线 HH:MM、相对时间、「已工作 N 秒」随之走动。其他模式没有
  // 时间显示，订阅不活跃（省一档每秒全树重渲）。
  let clock_subscription = match (timer, wall_clock, model.perspective) {
    (Some(source), Some(f), PsAi) =>
      source.subscription(interval_ms=1000.0, map=_frame => ClockUpdated(f()))
    _ => @moui.Subscription::none()
  }
  // 插件加载重试订阅（web 端）：浏览器实例化插件是异步的，首次加载可能
  // 看到空列表。插件就绪前每 300ms 重查一次；就绪后订阅自动停（条件
  // 不再满足 → 不再派生）。
  // 判据**不**看 `available`：web 端首轮加载可能看到空列表，而
  // `available` 要等 `PluginsScanned` 回来才置真——若拿它当条件，
  // 首轮空结果就把订阅挡在门外，永远不会重试。故只认「有没有插件描述」。
  let plugin_reload_subscription = match timer {
    Some(source) =>
      if !plugin_load_complete(model) {
        // **必须给唯一的 key**：`TimerSource::subscription` 的默认 key 是
        // "app:timer"，与运行/时钟/toast 订阅相同 → runtime 按 key 去重，
        // 同 key 的订阅只有一个生效（这里被运行订阅顶掉了，故重试从不发）。
        source.subscription(
          interval_ms=300.0,
          map=_frame => PluginReloadTick,
          key="app:plugin-reload",
          label="Plugin reload",
        )
      } else {
        @moui.Subscription::none()
      }
    None => @moui.Subscription::none()
  }
  @moui.Subscription::batch([
    run_subscription_plan, toast_subscription, clock_subscription, plugin_reload_subscription,
  ])
}

///|
/// 插件加载是否已完成（宿主侧的便捷判据）。
fn plugin_load_complete(model : Model) -> Bool {
  model.plugin_state.is_load_complete()
}

///|
/// Program 组合根。provider_submit 由平台入口注入（native 真实 worker；
/// Web 入口注入 noop 并声明 ai_available=false——浏览器没有 HTTP 通道，
/// AI 显式降级，不出假按钮）。
pub fn program(
  environment~ : @services.AppEnvironment = @services.AppEnvironment::new(),
  provider_submit~ : ProviderSubmit = @kernel.noop_provider_submit,
  compile_submit~ : CompileSubmit = @kernel.noop_compile_submit,
  launch_submit~ : LaunchSubmit = @kernel.noop_launch_submit,
  runtime_snapshot~ : RuntimeSnapshotFn = noop_runtime_snapshot,
  compile_cancel~ : () -> Unit = @kernel.noop_compile_cancel,
  build_submit~ : BuildSubmit = @kernel.noop_build_submit,
  build_cancel~ : () -> Unit = @kernel.noop_build_cancel,
  webview_controller~ : @webview_host.WebViewController? = None,
  preview_web~ : PreviewWebControls = @kernel.noop_preview_web_controls(),
  provider_config? : ProviderConfig,
  compile_track_available~ : Bool = false,
  export_available~ : Bool = false,
  immersive~ : Bool = false,
  pty~ : @kernel.PtyService[Msg] = @kernel.PtyService::unavailable(),
  focus_terminal~ : () -> Unit = fn() { () },
  profile~ : StudioProfile = Full,
  apply_locale~ : (String) -> Unit = _tag => (),
  /// 墙钟闭包（组合根映射平台 FFI 注入；缺省 = 常数钟）。时间戳/时长/
  /// 相对时间的唯一来源；订阅只在 AI 模式活跃（run_subscription）。
  wall_clock~ : (() -> StudioClock)? = None,
  /// AI 会话存储路径（M5）：非空 = native 持久化开启（init 读取 +
  /// 结构性事件写盘）；空 = 关闭（web 入口），UI 无持久化入口。
  sessions_store_path~ : String = "",
  /// 工程记录存储路径（G2）：`.studio/projects.json`（只存 root/module_name
  /// 摘要,启动重扫拿新鲜树）；空 = 关闭（web 入口）。
  projects_store_path~ : String = "",
  /// AI 能力可用性：浏览器没有 HTTP 通道，Web 入口传 false——composer
  /// 隐藏 + native 引导文案（显式降级，不出假按钮）。
  ai_available~ : Bool = true,
  /// 画布锚点帧查询（组合根注入，键 = "blocks-canvas"）。
  ///
  /// 调色板拖拽的指针换算（视口 → 链）需要画布内容节点的**布局帧**——
  /// 它只在 runtime 的布局结果里，update 侧本身拿不到。runtime 的
  /// 锚点注册表为每个带 key 的元素登记布局帧，组合根把
  /// `runtime.anchor_frame` 包成回调注入（与 `runtime_snapshot` 同一
  /// 先例）。缺省恒 None = 调色板拖拽落不下来（headless/测试入口）。
  canvas_frame~ : (String) -> @core.Rect? = _key => None,
  /// WASM 插件运行时门面（M8）：组合根注入真实后端（native = wasmoon
  /// 宿主；web = 浏览器 wasm 宿主）。缺省 = 不可用 → UI 不显示插件入口
  /// （与 `ai_available=false` 同款纪律）。
  plugin_bridge~ : @plugin_contract.PluginBridge = @plugin_contract.PluginBridge::unavailable(),
) -> @moui.Program[Model, Msg] {
  let services = environment.services()
  let timer = environment.timer()
  let submit = provider_submit
  let submit_compile = compile_submit
  let submit_launch = launch_submit
  let take_snapshot = runtime_snapshot
  let cancel_compile = compile_cancel
  let submit_build = build_submit
  let web_controls = preview_web
  let on_locale = apply_locale
  let wall = wall_clock
  // 插件运行时门面（M8）：组合根注入的真实后端；不可用时 UI 不显示插件入口。
  let plugins = plugin_bridge

  // 预览 web 控制注入(M2-2):槽位供视图与处理器读取
  install_preview_web(webview_controller, Some(preview_web))
  // 类型化服务容器（M1 内核化）：平台能力集中一处，事件监听器与消息臂
  // 经它取能力；provider 的选择已经由上面注入的闭包决定。
  // 高亮服务（M6）：moonbit 词法器随内核注册；DSL 词法走既有直连扫描
  // （关键字表依赖会话内 UI 语言，provider 注册表供未来消费者按 id 分派）
  let highlight = @kernel.HighlightService::new()
  highlight.register({ language: "moonbit", run: @kernel.moonbit_highlight, })
  let svc : @kernel.StudioServices[Msg] = {
    provider_submit: submit,
    compile_submit: submit_compile,
    compile_cancel: cancel_compile,
    build_submit: submit_build,
    build_cancel,
    launch_submit: submit_launch,
    files: services.files(),
    preview_web: web_controls,
    highlight,
  }
  // 事件总线（M1 内核化）：组合根是唯一注册点。监听器是纯函数——把事件
  // 翻译成后续消息，副作用由那些消息的 update 臂经 svc 执行。
  let bus : @kernel.EventBus[StudioEvent, Msg] = @kernel.EventBus::new()
  // 代码工程写盘（SelectTemplate / 提案采纳 / 迁移器的汇合点）
  bus.on("studio.code_project", fn(event) {
    match event {
      EvCodeProjectWrite(dir, form_mbt, handlers_mbt, project_data) =>
        [CodeProjectWriteRequested(dir, form_mbt, handlers_mbt, project_data)]
      _ => []
    }
  })
  // 程序 IR 快照（folder projects）：恢复 / AI 继续编辑的事实源
  bus.on("studio.snapshot", fn(event) {
    match event {
      EvProgramSnapshotWrite(path, json) => [SnapshotWriteRequested(path, json)]
      _ => []
    }
  })
  // 构建派发（ProjectBuildRun 过门后的执行通道）
  bus.on("studio.build", fn(event) {
    match event {
      EvBuildSubmit(kind, root, entry_rel) =>
        [
          BuildDispatchRequested(ProjectBuildRequest::{ kind, root, entry_rel, }),
        ]
      _ => []
    }
  })
  // AI 会话存储（M5）：只有组合根配置了路径才注册——web/裸测试组合根
  // 不注册，EvAiSessionsDirty 排空零开销。
  if sessions_store_path != "" {
    bus.on("studio.ai_sessions", fn(event) {
      match event {
        EvAiSessionsDirty => [AiSessionsStoreWriteRequested]
        _ => []
      }
    })
  }
  // 工程记录存储（G2）：同款纪律,EvProjectsDirty → 写盘请求。
  if projects_store_path != "" {
    bus.on("studio.projects", fn(event) {
      match event {
        EvProjectsDirty => [ProjectsStoreWriteRequested]
        _ => []
      }
    })
  }
  // webview 命令（Web 预览重建回执）
  bus.on("studio.preview_web", fn(event) {
    match event {
      EvPreviewWebNavigate(url) => [PreviewNavigate(url)]
      EvPreviewWebReload => [PreviewReload]
      _ => []
    }
  })
  @moui.Program::new_with_environment(
    init=() => {
      let base = initial_model(
        provider_config?,
        compile_track_available~,
        export_available~,
        immersive~,
        pty_available=pty.available && !(profile is Teaching),
        profile~,
        ai_available~,
        // 插件的装卸能力与插件根目录：组合根从运行时门面抄来
        // （渲染层只有 model，拿不到 plugin_bridge）。
        plugin_install_available=plugin_bridge.can_install,
        plugins_root=plugin_bridge.plugins_root,
      )
      // 组合根注入了墙钟就用真实时刻播种 Model.clock（常数钟只兜底）
      let model = match wall {
        Some(f) => { ..base, clock: f(), }
        None => base
      }
      // 会话存储（M5）：配置了路径才读；文件不存在（首跑）= Failure，
      // 处理臂保持默认会话不声不响（坏文件才 with_notice）。
      let load_effect = if sessions_store_path != "" {
        services
        .files()
        .read_text(sessions_store_path)
        .effect(map=result => AiSessionsStoreLoaded(result))
      } else {
        @moui.Effect::none()
      }
      // 工程记录存储（G2）：同款;Loaded 臂解码后逐 root 静默重扫。
      let projects_load_effect = if projects_store_path != "" {
        services
        .files()
        .read_text(projects_store_path)
        .effect(map=result => ProjectsStoreLoaded(result))
      } else {
        @moui.Effect::none()
      }
      (
        model,
        @moui.Effect::batch([
          services
          .settings()
          .read(LANGUAGE_SETTINGS_KEY)
          .effect(map=result => LanguageLoaded(language_tag_of(result))),
          services
          .settings()
          .read(DRAFT_SETTINGS_KEY)
          .effect(map=result => DraftLoaded(result)),
          services
          .settings()
          .read(PLUGINS_SETTINGS_KEY)
          .effect(map=result => PluginsLoaded(result)),
          services
          .settings()
          .read(UI_DARK_SETTINGS_KEY)
          .effect(map=result => UiDarkLoaded(result)),
          load_effect,
          projects_load_effect,
          // WASM 插件系统(M8):启动时请求加载插件。本端没有插件运行时
          // (web 入口 / 教学版 profile)时这条效果不做事——UI 侧按
          // 「能力缺席就不留空页」纪律不显示插件页签。
          @moui.Effect::send(PluginsLoadRequested),
        ]),
      )
    },
    update=(model, msg) => {
      @chrome.set_ui_dark(model.ui_dark)
      let (next0, effect0) = match msg {
        // 调色板拖拽的视口上报：换算需要画布锚点帧——只有这个闭包拿得到
        // 组合根注入的回调（`canvas_frame`），所以在通用分流之前接住。
        PaletteDragPointer(pointer) =>
          update_palette_drag_pointer(model, canvas_frame, pointer)
        PaletteDropAt(pointer, avail_width) =>
          update_palette_drop_at(model, canvas_frame, pointer, avail_width)
        // 事件驱动消息（M1 内核化）：由事件总线从 outbox 翻译而来，副作用
        // 经服务容器执行——监听器保持纯函数，这里才是副作用的家。
        CodeProjectWriteRequested(dir, form_mbt, handlers_mbt, project_data) =>
          (
            model,
            code_project_write_effect(
              services.files(),
              dir~,
              form_mbt~,
              handlers_mbt~,
              project_data~,
            ),
          )
        SnapshotWriteRequested(path, json) =>
          (
            model,
            services
            .files()
            .write_text(path, json)
            .effect(map=r => SnapshotWriteSaved(r)),
          )
        BuildDispatchRequested(request) =>
          (
            model,
            @moui.Effect::dispatch(emit => {
              submit_build(request.kind, request.root, request.entry_rel, result => {
                emit(ProjectBuildFinished(request.kind, result))
              })
            }),
          )
        PreviewNavigate(url) => (model, (svc.preview_web.navigate)(url))
        PreviewReload => (model, (svc.preview_web.reload)())
        SetBottomHeight(h) =>
          (
            { ..model, bottom_height: h.clamp(min=100.0, max=1200.0), },
            @moui.Effect::none(),
          )
        // 终端聚焦请求（M8）：经组合根注入的回调把键盘焦点交给终端节点
        // （runtime.focus_key("terminal-input")——app 不接触 runtime）
        FocusTerminalRequest => {
          focus_terminal()
          (model, @moui.Effect::none())
        }
        // 「停止编译」= 真终止：清 UI 状态之外还要杀掉正在跑的 moon
        // 子进程（旧实现只清状态，工具链继续后台跑完，进程表可见）。
        CompileStopped => {
          cancel_compile()
          update_pure(model, msg)
        }
        // AI 会话存储写盘（M5）：事件总线从 EvAiSessionsDirty 翻译而来；
        // 只有配置了路径的组合根会发出这条消息（监听器按路径注册）。
        AiSessionsStoreWriteRequested =>
          if sessions_store_path != "" {
            ensure_studio_dir()
            (
              model,
              services
              .files()
              .write_text(
                sessions_store_path,
                @ai.encode_ai_sessions(model.ai_sessions),
              )
              .effect(map=result => AiSessionsStoreSaved(result)),
            )
          } else {
            (model, @moui.Effect::none())
          }
        // 工程记录存储写盘（G2）：EvProjectsDirty 翻译而来,同款纪律。
        ProjectsStoreWriteRequested =>
          if projects_store_path != "" {
            ensure_studio_dir()
            (
              model,
              services
              .files()
              .write_text(projects_store_path, encode_project_store(model))
              .effect(map=result => ProjectsStoreSaved(result)),
            )
          } else {
            (model, @moui.Effect::none())
          }
        ProjectsStoreSaved(result) =>
          match result {
            Success(_) | Cancelled => (model, @moui.Effect::none())
            Failure(error) =>
              (push_toast(model, error.message, true), @moui.Effect::none())
          }

        // 打开项目是覆盖性动作：有未保存修改时先要确认（破坏性操作
        // 确认纪律）。确认续行带 `open_confirmed` 一次性放行标记——
        // 放行即复位，标记不会泄漏到下一次打开。
        OpenRequested =>
          if model.dirty &&
            model.pending_confirm is None &&
            !model.open_confirmed {
            update_pure(model, RequestConfirm(CkOpen))
          } else {
            let (next, effect) = update_with_provider(
              model, msg, services, submit, submit_launch, on_locale,
            )
            ({ ..next, open_confirmed: false, }, effect)
          }
        SaveRequested
        | SavePathPicked(_)
        | SaveCompleted(_)
        | OpenPathPicked(_)
        | OpenReadCompleted(_)
        | ExportRequested
        | ExportDirPicked(_)
        | ExportFileWritten(_)
        | DraftLoaded(_)
        // 产物旁路动作（复制路径 / 在文件夹中打开 / **一键启动**）也必须走
        // **这一条**分支：它们要碰剪贴板、文件管理器与进程，属于服务流；
        // 纯转移链遇到它们返回 None（见 update_run_msgs），不在这里接住
        // 就会被静默丢弃——按钮点了没反应。
        | CopyArtifactPath(_)
        | CopyAiMessage(_)
        | RevealArtifact(_)
        | RunArtifact(_)
        | ArtifactActionDone(_)
        | GenerateProposal
        | RepairProposal
        | RealGenerationFinished(_)
        | ExplainHandler
        | ChatSubmit
        | RealChatFinished(_)
        | SwitchLanguage
        | LanguageLoaded(_) =>
          update_with_provider(
            model, msg, services, submit, submit_launch, on_locale,
          )
        _ => {
          // 默认臂走 **update_with_services**（它的默认臂就是 update_pure，
          // 是严格超集）：导入工程/表单设计器/语义补丁等服务消息只有这
          // 一层接得住——此前默认臂直通 update_pure，导入按钮点了没反应
          //（服务消息被静默丢弃，实测缺陷）。
          let (next, effect) = update_with_services(
            model,
            msg,
            services,
            pty~,
            plugin_bridge=plugins,
          )
          // 运行时检查器挂载：只有「打开 Runtime 页签 / 显式刷新」两条
          // 路径会真正采样（O(节点数) 的全树遍历），其余消息零开销通过。
          // effect 必须与原 effect 合并——确认卡的打开续行（CkOpen 的
          // Effect::dispatch(OpenRequested)）就走在 update_pure 里。
          let (next2, refresh_effect) = runtime_refresh_attached(
            next, msg, take_snapshot,
          )
          (next2, @moui.Effect::batch([effect, refresh_effect]))
        }
      }
      // 终端派生触发（M5）：AI 模式 + 终端页签在位 + 未派生 + 本端有
      // PTY 能力 → 派生一次（句柄经 TerminalSpawned 回执挂上；非 flag——
      // 读的是动作后的界面状态）。别处不再有派生入口。
      // 终端聚焦请求（M8）：进 AI 模式或选终端页签时，请宿主把键盘焦点
      // 交给终端节点（Effect::send 下一趟 update 到达——届时面板已渲染）
      let terminal_focus_effect = match msg {
        SetBottomTab(BtTerminal) | SetPerspective(PsAi) =>
          @moui.Effect::send(FocusTerminalRequest)
        _ => @moui.Effect::none()
      }
      // 终端全模式可用（M8 用户反馈①②）：触发不限模式——页签在哪个
      // 模式被选中，PTY 就在那里派生
      let terminal_spawn_effect = if next0.bottom_tab is BtTerminal &&
        next0.terminal_open &&
        next0.terminal.handle is None &&
        pty.available {
        @moui.Effect::dispatch(emit => {
          let handle = (pty.spawn)(
            80,
            24,
            text => TerminalOutput(text),
            () => TerminalClose,
            emit,
          )
          emit(TerminalSpawned(handle))
        })
      } else {
        @moui.Effect::none()
      }
      // 插件面板视图派生（M8）：插件加载完 / 切到插件页签后，对**还没拿到
      // 视图的面**发起一次请求。
      //
      // 两个守卫缺一不可：
      // 1. 「还没拿到」——有缓存就不重复要；
      // 2. 「还没请求过」——同一个面每次重渲都会走到这里，没有它就会把
      //    worker 队列打满。
      //
      // 请求走 `PluginPanelRequest` 消息（在 update 臂里发 effect），**不**
      // 在这里直接调插件——插件是不受信任的代码，只能在 worker 上跑。
      let panels_to_request = panels_needing_view(next0)
      let next1 = if panels_to_request.is_empty() {
        next0
      } else {
        mark_panels_requested(next0, panels_to_request)
      }
      let plugin_view_effect = if panels_to_request.is_empty() {
        @moui.Effect::none()
      } else {
        @moui.Effect::batch(
          panels_to_request.map(fn(entry) {
            @moui.Effect::send(PluginPanelRequest(entry.0, entry.1))
          }),
        )
      }
      // 事件出口排空（M1 内核化）：本趟 update 发出的全部事实经事件总线
      // 翻译为后续消息（副作用在那些消息的臂里经 svc 执行）。取代旧的
      // preview_web diff / build busy 上升 / code_project flag 三个消费点。
      let events_effect = @kernel.fire_events(next1.outbox, bus)
      let compile_effect = if compile_submit_needed(model, next0) {
        let json = @codec.encode_program(next0.program)
        let name = sanitize_export_name(next0)
        @moui.Effect::dispatch(emit => {
          submit_compile(
            json,
            name,
            progress => emit(CompileProgress(progress)),
            result => {
              match result {
                Ok(report) => emit(CompileRunFinished(report))
                Err(message) => emit(CompileRunFailed(message))
              }
            },
          )
        })
      } else {
        @moui.Effect::none()
      }
      // 集中脏标记 + 草稿自动保存：程序编码偏离基线即标脏（标题旁 ●）；
      // 内容相对上次草稿有变化才写 settings，运行期 30fps 的 RunTick
      // 不改程序，不会反复写。
      let encoding = @codec.encode_program(next1.program)
      let dirty = encoding != next1.saved_encoding
      let should_write = dirty && encoding != next1.draft_encoding
      let next = {
        ..next1,
        // 事件已排空：outbox 归零（与旧 flag 的「消费即清位」同语义）
        outbox: [],
        dirty,
        draft_encoding: if should_write {
          encoding
        } else {
          next1.draft_encoding
        },
      }
      let effect = if should_write {
        @moui.Effect::batch([
          effect0,
          events_effect,
          compile_effect,
          terminal_spawn_effect,
          terminal_focus_effect,
          plugin_view_effect,
          services
          .settings()
          .write(DRAFT_SETTINGS_KEY, encoding)
          .effect(map=_ => SetNotice("")),
        ])
      } else {
        @moui.Effect::batch([
          effect0, events_effect, compile_effect, terminal_spawn_effect, terminal_focus_effect,
          plugin_view_effect,
        ])
      }
      (next, effect)
    },
    // 壳按真实视口自适应：ViewEnvironment 提供 viewport_size，
    // 顶栏/状态栏按窗口宽铺满、中心列吃剩余宽度、底栏按视口宽铺。
    view=(model, env) => {
      let viewport = env.viewport_size()
      // 沉浸式标题栏：把顶部那一条 `@chrome.WINDOW_CHROME_HEIGHT` 声明成「按住可拖窗」
      // 的区域。无边框窗口没有系统标题栏，不声明这块就**完全没法移动窗口**。
      //
      // 这里是唯一同时拿得到 `services`（组合根闭包）与真实视口（`env`）的
      // 地方，所以声明放在视图构建期。声明是**状态**不是命令：同一矩形重复
      // 声明不推进 revision，宿主按 revision 去重，逐帧重发开销为零。
      //
      // **必须把右侧动作簇排除掉**：AppKit 的 presenter 命中拖拽区时直接
      // `performWindowDragWithEvent:`，事件不再进入运行时——若拖拽区覆盖了
      // 运行/单步/编译，点它们会变成拖窗口（按钮「点了没反应」）。所以拖拽
      // 矩形只覆盖到动作簇左缘为止，宽度由 `topbar_actions_width` 与**渲染**
      // 共用同一个计算源，两侧不会漂移。
      //
      // 非沉浸式（Web 入口）必须清空——浏览器没有原生拖窗，
      // 留下一个「看起来能拖但拖不动」的区域只会误导。
      if model.immersive {
        let __drag_w = topbar_drag_width(
          model,
          translator(model),
          viewport.width,
        )
        services
        .platform()
        .window_drag()
        .set_region(
          Some(
            @core.Rect::new(
              x=topbar_drag_x(model),
              y=0.0,
              width=__drag_w,
              height=@chrome.WINDOW_CHROME_HEIGHT,
            ),
          ),
        )
      } else {
        services.platform().window_drag().set_region(None)
      }
      view_with_viewport(model, viewport)
    },
    subscriptions=model => run_subscription(model, timer, wall),
  ).with_commands(commands=studio_program_commands)
}

///|
/// 真实 provider 请求规格的统一组装：endpoint/model/key 全部取当前配置
/// （设置面板热改即生效），system/prompt/history/json_mode/on_chunk 由
/// 各提交臂给。
fn provider_spec(
  model : Model,
  system~ : String,
  prompt~ : String,
  history~ : Array[(String, String)],
  json_mode~ : Bool,
  on_chunk~ : ((String) -> Unit)?,
) -> @kernel.ProviderRequestSpec {
  {
    endpoint: model.ai_ui.provider_endpoint,
    key: model.ai_ui.provider_key,
    model: model.ai_ui.provider_model,
    system,
    prompt,
    history,
    json_mode,
    on_chunk,
  }
}

///|
/// 带真实 provider 的服务流（GenerateProposal 走网络）。
fn update_with_provider(
  model : Model,
  msg : Msg,
  services : @services.AppServices,
  submit : ProviderSubmit,
  submit_launch : LaunchSubmit,
  apply_locale : (String) -> Unit,
) -> (Model, @moui.Effect[Msg]) {
  match msg {
    // **一键启动产物**：脱离 Studio 生命周期起进程（见 services/launch_native）。
    //
    // 为什么走 effect 而不是直接调：`spawn` 是阻塞式系统调用 + 可能触发的
    // 首次执行校验，放在 UI 线程会让点击卡顿。effect 把它交给 worker，UI
    // 立刻拿到「正在启动」的反馈。
    RunArtifact(path) =>
      (
        push_toast(
          model,
          text(translator(model), "app.compile.launching"),
          false,
        ),
        @moui.Effect::dispatch(emit => {
          submit_launch(path, result => {
            // 启动执行器回的是裸 `Result`（它不起服务任务），在这里抬成
            // `ServiceTaskResult`——回执消息只认一种结果词汇，视图层因此
            // 不必为「哪条路来的」分叉。
            let outcome = match result {
              Ok(_) => @services.ServiceTaskResult::Success(())
              Err(message) =>
                @services.ServiceTaskResult::Failure(
                  @services.ServiceError::unavailable(message),
                )
            }
            emit(ArtifactActionDone(ArtifactLaunch, outcome))
          })
        }),
      )
    SwitchLanguage => {
      let (switched, effect) = update_pure(model, SwitchLanguage)
      let tag = switched.language.tag()
      apply_locale(tag)
      (
        switched,
        @moui.Effect::batch([
          effect,
          services
          .settings()
          .write(LANGUAGE_SETTINGS_KEY, tag)
          .effect(map=_ => SetNotice("")),
        ]),
      )
    }
    LanguageLoaded(tag) => {
      let wanted = ui_language_from_tag(tag)
      let next = sync_code_draft({ ..model, language: wanted, })
      apply_locale(next.language.tag())
      (next, @moui.Effect::none())
    }
    // 解释 = **本地确定性讲解**：讲解文本由 IR 结构直接推导（@explain
    // 纯函数，见 domain/explain），不经过模型、不读取 provider 凭据——
    // Web / 未配置密钥同样可用。修复实测缺陷：旧实现名义上是「本地确定性
    // 讲解」，实际第一行就先查 key，没配密钥只会得到一条接通引导。
    // 产出落两处：转录卡（markdown，立即结算——没有网络回执可等）与
    // model.explanation（decision bar 读数）。
    ExplainHandler =>
      match current_handler(model) {
        None => (model, @moui.Effect::none())
        Some(handler) => {
          let lang = match model.language {
            ZhHans => @explain.Zh
            En => @explain.En
          }
          let explanation = @explain.explain_handler(
            model.program,
            handler,
            lang,
          )
          let carded = push_ai_card({ ..model, prompt_error: "", }, AiCard::{
            kind: CardExplanation,
            title: text(translator(model), "app.ai.card.explain"),
            body: explanation,
            steps: [],
            steps_done: 0,
            progress: 0,
            diff_lines: [],
            code_blocks: [],
            settled: true,
            settled_note: "",
            seq: 0,
            at: 0,
          })
          (follow_transcript({ ..carded, explanation, }), @moui.Effect::none())
        }
      }
    // 修复 = **可审查的 AI 修复提案**：把当前草稿 + 语法诊断交给 provider，
    // 走与生成同一条提案校验链（JSON 提案 → 校验 → 待采纳 diff 卡，
    // 采纳/拒绝由人决定）。修复实测缺陷：旧实现把「修复」路由到
    // RestoreCodeDraft——只是把草稿打回 IR 规范渲染（丢手改），从未产出
    // 任何可审查的提案。没有凭据时如实给接通引导（同生成路径）。
    RepairProposal =>
      if !model.ai_available || model.ai_ui.provider_key == "" {
        (
          {
            ..model,
            prompt_error: text(translator(model), "app.ai.key_needed"),
          },
          @moui.Effect::none(),
        )
      } else {
        match current_handler(model) {
          None => (model, @moui.Effect::none())
          Some(handler) => {
            // 忙碌占位卡与生成同款（回执到达由 drop_ai_busy_card 摘掉），
            // 标题区分来源——审计上「生成」与「修复」可分辨。
            let busy = push_ai_card(
              { ..model, prompt_error: "", ai_busy: true, },
              AiCard::{
                kind: @ai.CardPlan,
                title: text(translator(model), "app.ai.busy.repair"),
                body: "",
                steps: [],
                steps_done: 0,
                progress: 0,
                diff_lines: [],
                code_blocks: [],
                settled: false,
                settled_note: "",
                seq: 0,
                at: 0,
              },
            )
            (
              busy,
              @moui.Effect::dispatch(emit => {
                submit(
                  provider_spec(
                    model,
                    system=@proposals.repair_system_prompt(),
                    prompt=@proposals.repair_user_prompt(
                      model.program,
                      handler,
                      model.code_draft,
                      model.code_error,
                    ),
                    history=[],
                    json_mode=true,
                    on_chunk=None,
                  ),
                  // 回执复用生成的落卡链：校验 → 待采纳 diff 卡
                  result => emit(RealGenerationFinished(result)),
                )
              }),
            )
          }
        }
      }
    GenerateProposal =>
      if !model.ai_available || model.ai_ui.provider_key == "" {
        (
          {
            ..model,
            prompt_error: text(translator(model), "app.ai.key_needed"),
          },
          @moui.Effect::none(),
        )
      } else {
        // 生成反馈（实测缺陷：提交后十几秒零反馈）：网络回执那段没有分片
        // 可流（JSON mode 整包返回），但「正在生成提案…」的计划卡必须立刻
        // 进时间线——`ai_busy` 只换发送键为停止态，不足以说明点在等什么。
        // 回执到达时由 drop_ai_busy_card 摘掉（成功/失败两条路都摘）。
        let busy = push_ai_card({ ..model, prompt_error: "", ai_busy: true, }, AiCard::{
          kind: @ai.CardPlan,
          title: text(translator(model), "app.ai.busy"),
          body: "",
          steps: [],
          steps_done: 0,
          progress: 0,
          diff_lines: [],
          code_blocks: [],
          settled: false,
          settled_note: "",
          seq: 0,
          at: 0,
        })
        (
          busy,
          @moui.Effect::dispatch(emit => {
            // 提案要求 JSON 输出（G1）。**必须带当前程序**：提案是 patch，
            // patch 的对象（控件/变量/子程序名）不随诉求出现在 prompt 里，
            // 模型就只能凭空发明名字——实测「改按钮文案」落成 + 新按钮
            // （见 @proposals.proposal_user_prompt 注释）。
            submit(
              provider_spec(
                model,
                system=@proposals.proposal_system_prompt(),
                prompt=@proposals.proposal_user_prompt(
                  model.program,
                  model.ai_sessions.current().prompt_draft,
                ),
                history=[],
                json_mode=true,
                on_chunk=None,
              ),
              result => emit(RealGenerationFinished(result)),
            )
          }),
        )
      }
    RealChatFinished(result) => {
      let titled = text(translator(model), "app.ai.chat.title")
      match result {
        Ok(reply) => {
          // 分片已流进预置卡：结算为全文，不再另推新卡
          let settled = settle_streaming_card(
            { ..model, ai_busy: false, ai_streaming: false, },
            titled,
            reply,
          )
          (settled, @moui.Effect::none())
        }
        Err(message) => {
          let errored = push_error_card(
            { ..model, ai_busy: false, ai_streaming: false, },
            message,
          )
          (errored, @moui.Effect::none())
        }
      }
    }
    // 纯聊天真提交（G1）：带多轮历史、纯文本；无 key/不可用给引导。
    ChatSubmit =>
      if !model.ai_available || model.ai_ui.provider_key == "" {
        (
          {
            ..model,
            prompt_error: text(translator(model), "app.ai.key_needed"),
          },
          @moui.Effect::none(),
        )
      } else {
        let history = chat_history(model)
        // 流式回复卡预置：分片追加进它，完成时结算为全文
        let streaming = push_streaming_card(
          { ..model, ai_busy: true, ai_streaming: true, },
          text(translator(model), "app.ai.chat.title"),
        )
        (
          streaming,
          @moui.Effect::dispatch(emit => {
            submit(
              provider_spec(
                model,
                system=chat_system_prompt(),
                prompt=model.ai_sessions.current().prompt_draft,
                history~,
                json_mode=false,
                on_chunk=Some(chunk => emit(StreamChunk(chunk))),
              ),
              result => emit(RealChatFinished(result)),
            )
          }),
        )
      }
    _ => update_with_services(model, msg, services)
  }
}

///|
/// 生成源逆解析门面：测试与未来「粘贴代码 → 积木」入口共用的唯一通道
/// （app 不直接散用 @blocks_code,导入面收敛于此）。
pub fn parse_generated_source(
  source : String,
  stmt_lines : Array[@export.StmtLine],
) -> @blocks_code.ParsedHandlerSource {
  @blocks_code.parse_generated_source(source, stmt_lines)
}
