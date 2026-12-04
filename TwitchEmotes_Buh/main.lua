local issecretvalue = issecretvalue or function()
    return false
end

local CUSTOM_EMOTE_PATTERN = "|T(Interface\\AddOns\\TwitchEmotes_Buh\\emotes\\[^|]-%.tga)([^|]*)|t"
local buh_FrameState = setmetatable({}, { __mode = "k" })
local buh_MirrorCallbacks = setmetatable({}, { __mode = "k" })
local buh_ChattynatorFrames = setmetatable({}, { __mode = "k" })
local replaceWidth, replaceHeight

local function buh_GetFrameState(frame)
    local state = buh_FrameState[frame]
    if state == nil then
        state = {
            lineInfos = {},
            lineCount = 0,
            animatedLines = {},
            animatedCount = 0,
            animating = false,
            wasShown = false,
        }
        buh_FrameState[frame] = state
    end
    return state
end

local function buh_FontStringHasAnimatedEmote(fontstring)
    if not fontstring or (fontstring.IsForbidden and fontstring:IsForbidden()) then
        return false
    end
    local txt = fontstring:GetText()
    if txt == nil or issecretvalue(txt) then
        return false
    end
    for imagepath in txt:gmatch(CUSTOM_EMOTE_PATTERN) do
        if TwitchEmotes_animation_metadata[imagepath] ~= nil then
            return true
        end
    end
    return false
end

local function buh_ShouldUpdateFrame(frame)
    local state = buh_GetFrameState(frame)

    if frame == nil or not frame:IsShown() or frame.visibleLines == nil then
        state.wasShown = false
        return false
    end

    local changed = not state.wasShown
    state.wasShown = true

    local lines = frame.visibleLines
    local cached = state.lineInfos
    local count = #lines

    for i = 1, count do
        local info = lines[i].messageInfo or lines[i]
        if cached[i] ~= info then
            cached[i] = info
            changed = true
        end
    end

    if count ~= state.lineCount then
        for i = count + 1, state.lineCount do
            cached[i] = nil
        end
        state.lineCount = count
        changed = true
    end

    if changed then
        local animated = state.animatedLines
        local n = 0
        for i = 1, count do
            if buh_FontStringHasAnimatedEmote(lines[i]) then
                n = n + 1
                animated[n] = i
            end
        end
        for i = n + 1, state.animatedCount do
            animated[i] = nil
        end
        state.animatedCount = n
        state.animating = n > 0
    end

    return state.animating
end

local function buh_GetDisplayFrame(source)
    local modules = EllesmereUI and EllesmereUI._ModuleNS
    local module = type(modules) == "table" and modules.EllesmereUIChat
    local windows = type(module) == "table" and module._chatWins
    local window = type(windows) == "table" and windows[source]
    local mirror = type(window) == "table" and window.smf
    if type(mirror) == "table" and type(mirror.IsShown) == "function"
        and not (mirror.IsForbidden and mirror:IsForbidden())
        and mirror:IsShown() and type(mirror.visibleLines) == "table" then
        return mirror
    end
    return source
end

local function buh_ReplaceEmote(imagepath, textureArgs)
    local animdata = TwitchEmotes_animation_metadata[imagepath]
    if animdata == nil then
        return nil
    end

    local framenum = TwitchEmotes_GetCurrentFrameNum(animdata)

    -- Standard Blizzard chat or autocomplete suggestions
    if replaceWidth ~= nil and replaceWidth ~= 16 and animdata.frameWidth > 32 then
        return TwitchEmotes_BuildEmoteFrameStringWithDimensions(
            imagepath, animdata, framenum, animdata.frameHeight, animdata.frameWidth
        )
    elseif replaceWidth ~= nil or replaceHeight ~= nil then
        return TwitchEmotes_BuildEmoteFrameStringWithDimensions(
            imagepath, animdata, framenum, replaceWidth, replaceHeight
        )
    end

    -- Mirrored surfaces (EllesmereUI / Chattynator):
    -- Fix swapped height/width from TwitchEmotes_BuildEmoteFrameString and scale width
    -- proportionally to whatever line height EllesmereUI uses while keeping offsets.
    local top = framenum * animdata.frameHeight
    local hStr, wStr, middle = textureArgs:match(
        "^:([^:]*):([^:]*)(:[^:]*:[^:]*:[^:]*:[^:]*:[^:]*:[^:]*:)[^:]*:[^:]*"
    )
    if not middle then
        return nil
    end

    local h = tonumber(hStr)
    local w = tonumber(wStr)
    if h and h > 0 then
        if h == animdata.frameWidth and w == animdata.frameHeight then
            h = animdata.frameHeight
            w = animdata.frameWidth
        else
            w = math.floor((h * animdata.frameWidth / animdata.frameHeight) + 0.5)
        end
        return "|T" .. imagepath .. ":" .. h .. ":" .. w .. middle .. top .. ":" .. (top + animdata.frameHeight) .. "|t"
    end

    return "|T" .. imagepath .. ":" .. hStr .. ":" .. wStr .. middle .. top .. ":" .. (top + animdata.frameHeight) .. "|t"
end

local function buh_UpdateEmoteInFontString(fontstring, widthOverride, heightOverride)
    if not fontstring or (fontstring.IsForbidden and fontstring:IsForbidden()) then
        return
    end
    local txt = fontstring:GetText()
    if txt == nil or issecretvalue(txt) then
        return
    end

    replaceWidth = widthOverride
    replaceHeight = heightOverride
    local nTxt = txt:gsub(CUSTOM_EMOTE_PATTERN, buh_ReplaceEmote)

    if nTxt ~= txt then
        fontstring:SetText(nTxt)
    end
end

local function buh_UpdateChatFrame(source)
    if not source or (source.IsForbidden and source:IsForbidden()) then
        return
    end

    local frame = buh_GetDisplayFrame(source)
    local mirrored = frame ~= source

    if mirrored and not buh_MirrorCallbacks[frame]
        and type(frame.AddOnDisplayRefreshedCallback) == "function" then
        buh_MirrorCallbacks[frame] = true
        frame:AddOnDisplayRefreshedCallback(function()
            buh_GetFrameState(frame).wasShown = false
            if Emoticons_Settings["ENABLE_ANIMATEDEMOTES"] then
                buh_UpdateChatFrame(source)
            end
        end)
    end

    if not buh_ShouldUpdateFrame(frame) then
        return
    end
    if mirrored and TwitchEmotes_HoverChatFrame == source then
        return
    end

    local lines = frame.visibleLines
    local state = buh_GetFrameState(frame)
    for n = 1, state.animatedCount do
        local visibleLine = lines[state.animatedLines[n]]
        if visibleLine and (not TwitchEmotes_HoverMessageInfo
            or visibleLine.messageInfo ~= TwitchEmotes_HoverMessageInfo) then
            if mirrored then
                buh_UpdateEmoteInFontString(visibleLine)
            else
                buh_UpdateEmoteInFontString(visibleLine, 28, 28)
            end
        end
    end
end

local function buh_UpdateChattynatorFrame(frame, hyperlinkHandler)
    if frame:IsForbidden() then
        return
    end
    if not frame:IsVisible() then
        buh_GetFrameState(frame).wasShown = false
        return
    end
    if TwitchEmotes_HoverChatFrame == hyperlinkHandler then
        return
    end
    if not buh_ShouldUpdateFrame(frame) then
        return
    end

    local state = buh_GetFrameState(frame)
    for n = 1, state.animatedCount do
        local line = frame.visibleLines[state.animatedLines[n]]
        if line and line:IsShown() then
            buh_UpdateEmoteInFontString(line)
        end
    end
end

-- Fix initial frame-0 height/width order when TwitchEmotes inserts our animated emotes
if type(Emoticons_RunReplacement) == "function" then
    local orig_Emoticons_RunReplacement = Emoticons_RunReplacement
    Emoticons_RunReplacement = function(msg, senderGUID, msgID)
        local res = orig_Emoticons_RunReplacement(msg, senderGUID, msgID)
        if type(res) ~= "string" or issecretvalue(res) then
            return res
        end
        replaceWidth = nil
        replaceHeight = nil
        return (res:gsub(CUSTOM_EMOTE_PATTERN, buh_ReplaceEmote))
    end
end

-- Hook base addon animator functions instead of overwriting them
hooksecurefunc("TwitchEmotesAnimator_UpdateEmoteInFontString", buh_UpdateEmoteInFontString)
hooksecurefunc("TwitchEmotesAnimator_UpdateChatFrame", buh_UpdateChatFrame)

if type(TwitchEmotesAnimator_RegisterChattynatorFrame) == "function" then
    hooksecurefunc("TwitchEmotesAnimator_RegisterChattynatorFrame", function(frame, hyperlinkHandler)
        if buh_ChattynatorFrames[frame] then
            return
        end
        buh_ChattynatorFrames[frame] = hyperlinkHandler
        hooksecurefunc(frame, "Render", function()
            buh_GetFrameState(frame).wasShown = false
            if Emoticons_Settings["ENABLE_ANIMATEDEMOTES"] then
                buh_UpdateChattynatorFrame(frame, hyperlinkHandler)
            end
        end)
    end)
end

if type(TwitchEmotesAnimator_OnUpdate) == "function" then
    hooksecurefunc("TwitchEmotesAnimator_OnUpdate", function()
        for frame, handler in pairs(buh_ChattynatorFrames) do
            buh_UpdateChattynatorFrame(frame, handler)
        end
    end)
end

function buh_startup()
    local suggestions = {}
    local i = 1

    for k, v in pairs(buh_emotes) do
        TwitchEmotes:AddEmote(k, k, v)
        suggestions[i] = k
        i = i + 1
    end

    buh_initsuggestions(suggestions)
end

function buh_concat(t1, t2)
    for i = 1, #t2 do
        t1[#t1 + 1] = t2[i]
    end
    return t1
end

function buh_initsuggestions(suggestions)
    if AllTwitchEmoteNames ~= nil and Emoticons_Settings ~= nil
        and Emoticons_RenderSuggestionFN ~= nil and Emoticons_Settings["ENABLE_AUTOCOMPLETE"] then

        buh_concat(suggestions, AllTwitchEmoteNames)
        table.sort(suggestions)

        for _, frameName in pairs(CHAT_FRAMES) do
            local frame = _G[frameName]
            if frame and frame.editBox then
                local maxButtonCount = 20

                SetupAutoComplete(frame.editBox, suggestions, maxButtonCount, {
                    perWord = true,
                    activationChar = ':',
                    closingChar = ':',
                    minChars = 2,
                    fuzzyMatch = true,
                    onSuggestionApplied = function(suggestion)
                        if UpdateEmoteStats ~= nil then
                            UpdateEmoteStats(suggestion, true, false, false)
                        end
                    end,
                    renderSuggestionFN = Emoticons_RenderSuggestionFN,
                    suggestionBiasFN = function(suggestion, text)
                        if TwitchEmoteStatistics ~= nil and TwitchEmoteStatistics[suggestion] ~= nil then
                            return TwitchEmoteStatistics[suggestion][1] * 5
                        end
                        return 0
                    end,
                    interceptOnEnterPressed = true,
                    addSpace = true,
                    useTabToConfirm = Emoticons_Settings["AUTOCOMPLETE_CONFIRM_WITH_TAB"],
                    useArrowButtons = true,
                })
            end
        end
    end
end

function buh_dump()
    local str = ""
    local i = 0

    for k, v in pairs(buh_emotes) do
        str = str .. "|Htel:name = " .. k .. "\npath = " .. v .. "|h|T" .. v .. "|t|h "

        i = i + 1
        if i == 8 then
            print(str)
            str = ""
            i = 0
        end
    end

    if i > 0 then
        print(str)
    end
end

buh_startup()