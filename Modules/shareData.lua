local _, ns = ...

local LibSerialize = LibStub("LibSerialize")
local LibDeflate = LibStub("LibDeflate")

local Share = ns.addon:NewModule("ShareData", "AceComm-3.0", "AceEvent-3.0", "AceTimer-3.0")

local PREFIX = "GLwa"
local GROUP_SYNC_DELAY = 2
local REQUEST_THROTTLE = 10
local REPLY_DEBOUNCE = 10
local ACK_WAIT = 4
local RECEIVE_WAIT = 45
local STALE_AFTER = 7 * 24 * 60 * 60

local data = ns.data

local wasInGroup = false
local lastRequestAt = 0
local suppressPush = false
local pendingAfterSend = false
local sendFullData
local inbound = {
    awaitingAcks = false,
    willReceive = false,
    gotAck = false,
    result = nil
}
local broadcast = {
    inProgress = false,
    sent = 0,
    total = 0,
    lastCompletedAt = nil,
    lastDuration = nil
}

local function teamKey(id)
    return tostring(id or 0)
end

local function groupChannel()
    if IsInGroup(LE_PARTY_CATEGORY_INSTANCE) and not IsInGroup(LE_PARTY_CATEGORY_HOME) then
        return "INSTANCE_CHAT"
    end
    if IsInRaid() then
        return "RAID"
    end
    return "PARTY"
end

local function notifyShareUI()
    ns.Fire("SHARE_STATUS_CHANGED")
end

function Share:Send(command, ...)
    if not IsInGroup() then
        return
    end
    local serialized = LibSerialize:Serialize(command, ...)
    local encoded = LibDeflate:EncodeForWoWAddonChannel(LibDeflate:CompressDeflate(serialized))
    local callback = command == "full_data" and self.progressCallback or nil
    self:SendCommMessage(PREFIX, encoded, groupChannel(), nil, "BULK", callback)
end

function Share:OnCommReceived(_, message, _, sender)
    local decoded = LibDeflate:DecodeForWoWAddonChannel(message)
    local inflated = decoded and LibDeflate:DecompressDeflate(decoded)
    if not inflated then
        return
    end

    local ok, command, a, b, c = LibSerialize:Deserialize(inflated)
    if not ok then
        return
    end

    if command == "data_version" then
        self:OnDataVersionReceived(sender, a, b)
    elseif command == "request_data" then
        self:OnRequestDataReceived(sender, a, b, c)
    elseif command == "data_ack" then
        self:OnDataAckReceived(sender, a, b)
    elseif command == "full_data" then
        self:OnFullDataReceived(sender, a)
    end
end

local function persistBroadcast()
    local db = ns.DB()
    db.lastShareAt = broadcast.lastCompletedAt
    db.lastShareDuration = broadcast.lastDuration
end

local function onSendProgress(_, sent, total)
    if not broadcast.inProgress then
        return
    end
    broadcast.sent = sent or 0
    broadcast.total = total or 0
    if broadcast.sent < broadcast.total then
        notifyShareUI()
        return
    end

    broadcast.inProgress = false
    broadcast.lastCompletedAt = time()
    if broadcast.startedAt then
        broadcast.lastDuration = GetTime() - broadcast.startedAt
    end
    broadcast.startedAt = nil
    persistBroadcast()
    notifyShareUI()
    if pendingAfterSend then
        pendingAfterSend = false
        sendFullData()
    end
end

function Share:ShareStatusView()
    if not ns.isSource then
        if inbound.awaitingAcks and not inbound.willReceive then
            return {inProgress = true, text = "Waiting for a source...", sent = 0, total = 1}
        end
        if inbound.willReceive then
            return {inProgress = true, text = "Receiving wishlist data...", sent = 1, total = 1}
        end
        local texts = {
            current = "Already up to date",
            nobody = "No one in the group can share data",
            missing = "Share didn't arrive. Try again."
        }
        if inbound.result == "updated" then
            return {inProgress = false, text = "Updated " .. date("%H:%M"), sent = 0, total = 1}
        end
        return {
            inProgress = false,
            text = texts[inbound.result] or "Not requested this session",
            sent = 0,
            total = 1
        }
    end

    if broadcast.inProgress then
        local total = broadcast.total or 0
        local sent = broadcast.sent or 0
        local text = "Sharing wishlists with group..."
        if total > 0 then
            text = format("Sharing wishlists with group... %d%%  %.1f / %.1f KB", math.floor(sent / total * 100),
                sent / 1024, total / 1024)
        end
        return {inProgress = true, text = text, sent = sent, total = math.max(total, 1)}
    end
    if self.replyTimer then
        return {inProgress = false, text = "Share queued, waiting for more people...", sent = 0, total = 1}
    end
    if broadcast.lastCompletedAt then
        local took = broadcast.lastDuration and format(" (took %ds)", math.floor(broadcast.lastDuration + 0.5)) or ""
        return {
            inProgress = false,
            text = "Last shared " .. date("%H:%M", broadcast.lastCompletedAt) .. took,
            sent = 0,
            total = 1
        }
    end
    return {inProgress = false, text = "Not shared this session", sent = 0, total = 1}
end

local function persistDataset()
    if not data.timestamp then
        return
    end
    ns.DB().sharedDataset = ns.CurrentPayload()
end

-- A source that prefers its own desktop dump never replaces it with another
-- client's share, even when that share is newer.
local function prefersOwnData()
    return ns.isSource and ns.Setting("sharing") == "SELF"
end

local function applyDataset(payload, fromCache)
    if type(payload) ~= "table" or not payload.timestamp or prefersOwnData() then
        return false
    end

    local differentTeam = teamKey(payload.teamID) ~= teamKey(data.teamID)
    local newer = not data.timestamp or payload.timestamp > data.timestamp
    if ns.isSource and differentTeam then
        return false
    end
    if not differentTeam and not newer then
        return false
    end

    ns.SetDataset(payload, fromCache and "cache" or "share")
    if not fromCache then
        persistDataset()
    end
    return true
end

local function hydrateFromCache()
    local cached = ns.DB().sharedDataset
    if type(cached) ~= "table" or not cached.timestamp then
        return
    end
    if ns.isSource and teamKey(cached.teamID) ~= teamKey(data.teamID) then
        return
    end
    applyDataset(cached, true)
end

sendFullData = function()
    if not ns.isSource or not data.timestamp or not IsInGroup() then
        return
    end
    if broadcast.inProgress then
        pendingAfterSend = true
        return
    end

    pendingAfterSend = false
    broadcast.inProgress = true
    broadcast.sent = 0
    broadcast.total = 0
    broadcast.startedAt = GetTime()
    notifyShareUI()

    Share:Send("full_data", ns.CurrentPayload())
end

function Share:BroadcastNow()
    if not ns.isSource or not data.timestamp then
        ns.Print("You have no wishlist data of your own to share. Install the wowaudit desktop client, or use /gwa share to request data instead.")
        return
    end
    if not IsInGroup() then
        ns.Print("Join a group to share wishlist data.")
        return
    end
    if broadcast.inProgress then
        return
    end

    suppressPush = false
    self:CancelPendingSend()
    sendFullData()
end

function Share:CancelPendingSend()
    if self.replyTimer then
        self:CancelTimer(self.replyTimer)
        self.replyTimer = nil
        notifyShareUI()
    end
end

function Share:AnnounceVersion()
    if not ns.isSource or not data.timestamp or not IsInGroup() then
        return
    end
    self:Send("data_version", data.timestamp, data.teamID or 0)
end

function Share:ScheduleReply()
    pendingAfterSend = false
    if self.replyTimer then
        self:CancelTimer(self.replyTimer)
    end

    self.replyTimer = self:ScheduleTimer(function()
        Share.replyTimer = nil
        if suppressPush then
            notifyShareUI()
            return
        end
        sendFullData()
    end, REPLY_DEBOUNCE)
    notifyShareUI()
end

function Share:RequestDataset(force)
    if not IsInGroup() then
        return
    end
    if not force and GetTime() - lastRequestAt < REQUEST_THROTTLE then
        return
    end

    lastRequestAt = GetTime()
    self:Send("request_data", data.timestamp, data.teamID or 0, ns.isSource)
end

function Share:CancelInboundWait()
    if self.ackTimer then
        self:CancelTimer(self.ackTimer)
        self.ackTimer = nil
    end
    if self.receiveTimer then
        self:CancelTimer(self.receiveTimer)
        self.receiveTimer = nil
    end
end

function Share:FinishInbound(result)
    inbound.awaitingAcks = false
    inbound.willReceive = false
    inbound.result = result
    self:CancelInboundWait()
    notifyShareUI()
end

function Share:RequestNow()
    if ns.isSource then
        return self:BroadcastNow()
    end
    if not IsInGroup() then
        ns.Print("Join a group to request wishlist data.")
        return
    end
    if inbound.awaitingAcks or inbound.willReceive then
        return
    end

    inbound.awaitingAcks = true
    inbound.willReceive = false
    inbound.gotAck = false
    inbound.result = nil
    self:CancelInboundWait()
    notifyShareUI()
    self:RequestDataset(true)

    self.ackTimer = self:ScheduleTimer(function()
        Share.ackTimer = nil
        inbound.awaitingAcks = false
        if inbound.willReceive then
            notifyShareUI()
            return
        end
        Share:FinishInbound(inbound.gotAck and "current" or "nobody")
    end, ACK_WAIT)
end

function Share:ScheduleGroupSync()
    if self.groupSyncTimer then
        return
    end

    self.groupSyncTimer = self:ScheduleTimer(function()
        Share.groupSyncTimer = nil
        if not IsInGroup() then
            return
        end

        suppressPush = false
        if ns.isSource then
            Share:AnnounceVersion()
        else
            Share:RequestDataset()
        end
    end, GROUP_SYNC_DELAY)
end

function Share:IsStaleVs(theirTimestamp, theirTeam)
    if not theirTimestamp then
        return false
    end
    if teamKey(theirTeam) ~= teamKey(data.teamID) then
        return not ns.isSource
    end
    return not data.timestamp or theirTimestamp > data.timestamp
end

function Share:ShouldReply(theirTimestamp, theirTeam, theyAreSource)
    if not ns.isSource or not data.timestamp then
        return false
    end
    if teamKey(theirTeam) ~= teamKey(data.teamID) then
        return not theyAreSource
    end
    return data.timestamp > (theirTimestamp or 0)
end

function Share:OnDataVersionReceived(sender, theirTimestamp, theirTeam)
    if ns.IsMe(sender) or not self:IsStaleVs(theirTimestamp, theirTeam) then
        return
    end
    self:RequestDataset()
end

function Share:OnRequestDataReceived(sender, theirTimestamp, theirTeam, theyAreSource)
    if ns.IsMe(sender) or not ns.isSource or not data.timestamp then
        return
    end

    local willSend = self:ShouldReply(theirTimestamp, theirTeam, theyAreSource)
    self:Send("data_ack", sender, willSend and "pending" or "current")
    if willSend then
        self:ScheduleReply()
    end
end

function Share:OnDataAckReceived(sender, forWhom, status)
    if ns.IsMe(sender) or not ns.IsMe(forWhom) then
        return
    end
    if not inbound.awaitingAcks and not inbound.willReceive then
        return
    end

    inbound.gotAck = true
    if status ~= "pending" then
        return
    end

    inbound.willReceive = true
    if not self.receiveTimer then
        self.receiveTimer = self:ScheduleTimer(function()
            Share.receiveTimer = nil
            if inbound.willReceive then
                Share:FinishInbound("missing")
            end
        end, RECEIVE_WAIT)
    end
    notifyShareUI()
end

function Share:OnFullDataReceived(sender, payload)
    if type(payload) ~= "table" then
        return
    end
    if ns.IsMe(sender) then
        self:CancelPendingSend()
        return
    end

    local adopted = applyDataset(payload, false)
    local sameTeam = teamKey(payload.teamID) == teamKey(data.teamID)
    local equalOrNewer = payload.timestamp and data.timestamp and payload.timestamp >= data.timestamp

    -- First-wins: another source already put this (or newer) data on the wire.
    if adopted or (sameTeam and equalOrNewer) then
        suppressPush = true
        self:CancelPendingSend()
    end

    if inbound.awaitingAcks or inbound.willReceive then
        self:FinishInbound(adopted and "updated" or "current")
    end
end

function Share:PLAYER_ENTERING_WORLD(_, isLogin, isReload)
    if isLogin or isReload then
        self:ScheduleGroupSync()
    end
end

function Share:GROUP_ROSTER_UPDATE()
    local grouped = IsInGroup()
    if grouped and not wasInGroup then
        self:ScheduleGroupSync()
    end
    wasInGroup = grouped
end

function Share:OnInitialize()
    self.progressCallback = onSendProgress

    local db = ns.DB()
    broadcast.lastCompletedAt = db.lastShareAt
    broadcast.lastDuration = db.lastShareDuration

    -- Hydrate the cached dataset so a consumer has data before grouping fires.
    -- Our own db.lua only replaces the cache when it is fresher.
    hydrateFromCache()
    if ns.isSource and data.timestamp then
        local cached = db.sharedDataset
        if type(cached) ~= "table" or teamKey(cached.teamID) ~= teamKey(data.teamID) or
            (cached.timestamp or 0) < data.timestamp then
            persistDataset()
        end
    end

    wasInGroup = IsInGroup()
    self:RegisterComm(PREFIX)
    self:RegisterEvent("PLAYER_ENTERING_WORLD")
    self:RegisterEvent("GROUP_ROSTER_UPDATE")
end

function ns.WishlistAgeWarning()
    if not data.timestamp then
        return nil
    end
    local age = time() - data.timestamp
    if age >= STALE_AFTER then
        return math.floor(age / (24 * 60 * 60))
    end
end
