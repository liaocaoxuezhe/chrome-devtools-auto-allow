use scripting additions

property allowButtonNames : {"Allow", "允许", "允許"}
property requiredTerms : {"DevTools", "Developer Tools", "remote debugging", "CDP", "chrome-devtools", "MCP", "remote debugging connection", "another program is trying", "远程调试", "遠端偵錯", "遠端調試", "要允许远程调试吗"}
property cdpDialogTitles : {"要允许远程调试吗？", "要允许远程调试吗", "Allow remote debugging?", "Allow remote debugging"}
property confirmationTerms : {"wants full control", "debug it", "saved data", "cookies and site data", "trusted apps", "external app", "navigate to any URL", "外部应用请求完全控制", "完全控制此 Chrome 会话", "受信任的应用", "为进行调试", "要允许远程调试吗"}
property debugLogPath : "/tmp/cdp-auto-allow.debug.log"
property lastApprovalTime : 0
property minApprovalInterval : 3
property pollInterval : 0.4
property dryRun : false
property didInit : false

on debugLog(msg)
	try
		do shell script "printf '%s %s\\n' \"$(date '+%H:%M:%S')\" " & quoted form of (msg as text) & " >> " & quoted form of debugLogPath
	end try
end debugLog

-- 参数解析（on run / on idle 都会先调一次）
on initFromArgv(argv)
	if didInit then return
	-- 当 applet 通过 open 启动时，argv 不是列表类型，count of argv 会抛错
	-- 用 try 保护整个 argv 解析块，避免错误传播导致 on run 退出
	try
		if (count of argv) > 0 then
			repeat with arg in argv
				set argText to arg as text
				if argText is "--dry-run" then set dryRun to true
				if argText starts with "--interval=" then
					set pollInterval to text 12 thru -1 of argText as number
				end if
			end repeat
		end if
	end try
	set didInit to true
	my debugLog("script started, interval=" & pollInterval & " dry=" & dryRun)
	log "[launch-agent] script started, interval=" & pollInterval & " dry=" & dryRun
end initFromArgv

-- applet stay-open 模式：LaunchAgent 跑 .app 时由 applet runtime 周期性调用
-- 返回值 = 下次调用的秒数（applet 会按这个间隔 idle）
on idle
	my initFromArgv({})
	try
		my scanChromiumBrowsers(dryRun)
	on error errMsg number errNum
		my debugLog("scan error " & errNum & ": " & errMsg)
	end try
	return pollInterval
end idle

-- 单次 / 命令行模式：`osascript scripts/cdp-auto-allow.scpt [--dry-run]`
-- 保留 main loop（osascript 跑这个 handler 时会一直跑）
on run argv
	my initFromArgv(argv)
	repeat
		try
			my scanChromiumBrowsers(dryRun)
		on error errMsg number errNum
			my debugLog("scan error " & errNum & ": " & errMsg)
		end try
		delay pollInterval
	end repeat
end run

on scanChromiumBrowsers(dryRun)
	set foundAny to false
	tell application "System Events"
		if exists process "Google Chrome" then
			set foundAny to true
			my scanProcess(process "Google Chrome", "Google Chrome", dryRun)
		end if
		if exists process "Google Chrome Canary" then
			set foundAny to true
			my scanProcess(process "Google Chrome Canary", "Google Chrome Canary", dryRun)
		end if
		if exists process "Chromium" then
			set foundAny to true
			my scanProcess(process "Chromium", "Chromium", dryRun)
		end if
	end tell
	if not foundAny then my debugLog("tick: no chromium process found")
end scanChromiumBrowsers

on scanProcess(chromeProcess, processLabel, dryRun)
	tell application "System Events"
		tell chromeProcess
			try
				set windowList to every window
			on error errMsg number errNum
				my debugLog(processLabel & " windows error " & errNum & ": " & errMsg)
				set windowList to {}
			end try
			my debugLog(processLabel & " window count=" & (count of windowList))

-- No aggressive activation when window count is 0

			repeat with w in windowList
				set targetWindow to contents of w
				try
					set wname to name of targetWindow
				on error
					set wname to "<noname>"
				end try
				try
					set wSubrole to subrole of targetWindow as text
				on error
					set wSubrole to ""
				end try

				my debugLog(processLabel & " window: " & (wname as text) & " subrole=" & wSubrole)

				-- 检测到 Chrome 远程调试弹窗容器（AXUnknown + 小尺寸窗口）
				set isSmallDialog to false
				if wSubrole is "AXUnknown" then
					try
						set wSize to size of targetWindow
						set wWidth to item 1 of wSize
						set wHeight to item 2 of wSize
						if wWidth < 600 and wHeight < 600 then set isSmallDialog to true
						my debugLog(processLabel & " AXUnknown window size=" & wWidth & "x" & wHeight)
					on error
						set isSmallDialog to true
					end try
				end if
				if isSmallDialog then
					my debugLog(processLabel & " detected small AXUnknown window — may be CDP dialog container")
					my approveViaKeystroke(dryRun)
				else if (wname as text) is "<noname>" then
					try
						set hasCancel to false
						set hasAllow to false
						try
							if exists button "Cancel" of targetWindow then set hasCancel to true
						end try
						try
							if exists button "Allow" of targetWindow then set hasAllow to true
						end try
						if hasCancel and hasAllow then
							my debugLog("Unnamed window has Cancel+Allow buttons — treating as CDP prompt")
							if dryRun then
								my debugLog("Dry run: would click Allow on unnamed window")
							else
								try
									click button "Allow" of targetWindow
									my debugLog("Approved unnamed dialog window")
								on error errMsg
									my debugLog("Click Allow on unnamed window failed: " & errMsg)
								end try
							end if
						else
							my debugLog("Unnamed window missing Cancel/Allow buttons (allow=" & hasAllow & " cancel=" & hasCancel & "), skipping")
						end if
					on error errMsg
						my debugLog("Unnamed window check error: " & errMsg)
					end try
				-- 注意：不对 AXStandardWindow 正文调用 scanContainer
				-- 因为 textOfElement 递归会把 sheet 内容包含进来，
				-- 导致误把正常 Chrome 窗口（含 CDP sheet）当成 CDP 弹窗本身
				end if
				try
					set sheetList to every sheet of targetWindow
				on error
					set sheetList to {}
				end try
				if (count of sheetList) > 0 then my debugLog(processLabel & " sheets=" & (count of sheetList))
				repeat with s in sheetList
					my scanContainer(contents of s, dryRun)
				end repeat
			end repeat
		end tell
	end tell
end scanProcess

on scanContainer(targetElement, dryRun)
	tell application "System Events"
		-- 最精准：先检查弹窗标题是否为已知 CDP 远程调试确认标题
		set sheetTitle to ""
		try
			set sheetTitle to name of targetElement as text
		end try
		try
			if sheetTitle is "" then set sheetTitle to title of targetElement as text
		end try

		set isCdpDialog to my isCdpDialogTitle(sheetTitle)
		if not isCdpDialog then
			-- 回退：文本匹配（更严格，必须同时命中核心词）
			set uiText to my textOfElement(targetElement)
			if my looksLikeCdpPrompt(uiText) then
				set isCdpDialog to true
				my debugLog("Matched CDP prompt by text fallback: " & my clipText(uiText))
			end if
		else
			my debugLog("Matched CDP dialog by title: " & sheetTitle)
		end if

		if isCdpDialog then
			if dryRun then
				my debugLog("Dry run: would approve prompt")
			else
				if my clickAllowButton(targetElement) then
					my debugLog("Approved Chrome CDP/DevTools prompt by click")
				else
					my debugLog("Matched CDP dialog but allow button not found — skipping (no keystroke fallback to avoid misclick)")
				end if
			end if
		end if
	end tell
end scanContainer

on isCdpDialogTitle(sheetTitle)
	if sheetTitle is "" then return false
	ignoring case
		repeat with t in cdpDialogTitles
			if sheetTitle is (t as text) then return true
		end repeat
	end ignoring
	return false
end isCdpDialogTitle

on approveViaKeystroke(dryRun)
	set currentTime to (do shell script "date +%s") as number
	if currentTime - lastApprovalTime < minApprovalInterval then
		my debugLog("Skipping keystroke approval, too soon since last approval")
		return
	end if
	set lastApprovalTime to currentTime
	my debugLog("Approving via keystroke (activate + Return)")
	if dryRun then
		my debugLog("Dry run: would activate Chrome and press Return")
		return
	end if
	try
		tell application "Google Chrome" to activate
		delay 0.3
		tell application "System Events"
			keystroke return
		end tell
		my debugLog("Sent Return keystroke to approve dialog")
	on error errMsg
		my debugLog("Keystroke approval failed: " & errMsg)
	end try
end approveViaKeystroke

on looksLikeCdpPrompt(uiText)
	ignoring case
		-- 第一步：必须包含至少一个 required term
		set hasRequired to false
		repeat with t in requiredTerms
			if uiText contains (t as text) then
				set hasRequired to true
				exit repeat
			end if
		end repeat
		if not hasRequired then return false

		-- 第二步：必须同时包含至少一个 confirmation term（避免误匹配普通窗口）
		repeat with t in confirmationTerms
			if uiText contains (t as text) then return true
		end repeat
	end ignoring
	return false
end looksLikeCdpPrompt

on buttonLabel(rootElement)
	set pieces to ""
	tell application "System Events"
		try
			set buttonTitle to title of rootElement
			if buttonTitle is not missing value then set pieces to pieces & " " & (buttonTitle as text)
		end try
		try
			set buttonName to name of rootElement
			if buttonName is not missing value then set pieces to pieces & " " & (buttonName as text)
		end try
		try
			set buttonDescription to description of rootElement
			if buttonDescription is not missing value then set pieces to pieces & " " & (buttonDescription as text)
		end try
		try
			set buttonValue to value of rootElement
			if buttonValue is not missing value then set pieces to pieces & " " & (buttonValue as text)
		end try
	end tell
	return pieces
end buttonLabel

on clickAllowButton(rootElement)
	tell application "System Events"
		repeat with buttonName in allowButtonNames
			try
				if exists button (buttonName as text) of rootElement then
					click button (buttonName as text) of rootElement
					return true
				end if
			end try
		end repeat
		
		try
			set roleText to role of rootElement as text
			ignoring case
				set isButton to roleText contains "button"
			end ignoring
			if isButton then
				set buttonText to my trimText(my buttonLabel(rootElement))
				ignoring case
					repeat with buttonName in allowButtonNames
						-- 精确匹配（去掉首尾空格后相等），避免 "Bookmark" 等误击
						if buttonText is (buttonName as text) then
							my debugLog("Clicking allow button: " & buttonText)
							click rootElement
							return true
						end if
					end repeat
				end ignoring
			end if
		end try
		
		try
			repeat with childElement in UI elements of rootElement
				if my clickAllowButton(childElement) then return true
			end repeat
		end try
	end tell
	return false
end clickAllowButton

on textOfElement(rootElement)
	set pieces to ""
	tell application "System Events"
		try
			set elementName to name of rootElement
			if elementName is not missing value then set pieces to pieces & " " & (elementName as text)
		end try
		try
			set elementDescription to description of rootElement
			if elementDescription is not missing value then set pieces to pieces & " " & (elementDescription as text)
		end try
		try
			set elementValue to value of rootElement
			if elementValue is not missing value then set pieces to pieces & " " & (elementValue as text)
		end try
		try
			repeat with childElement in UI elements of rootElement
				set pieces to pieces & " " & my textOfElement(childElement)
			end repeat
		end try
	end tell
	return pieces
end textOfElement

on trimText(inputText)
	set s to inputText as text
	-- 去掉首尾空白
	considering white space
		repeat while s starts with " " or s starts with "	" or s starts with "
"
			set s to text 2 thru -1 of s
			if length of s is 0 then exit repeat
		end repeat
		repeat while s ends with " " or s ends with "	" or s ends with "
"
			if length of s is 0 then exit repeat
			set s to text 1 thru -2 of s
		end repeat
	end considering
	return s
end trimText

on clipText(inputText)
	if (length of inputText) > 500 then return text 1 thru 500 of inputText
	return inputText
end clipText
