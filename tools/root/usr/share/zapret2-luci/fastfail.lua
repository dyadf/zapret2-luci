FFW = FFW or { conn = {}, last = {}, watched = 0, answered = 0, reset = 0, recovered = 0, synacks = 0, followed = 0, dev = {},
	win = {}, abn = 0, ab = { at = 0, rt = 0, ap = 0, rp = 0 }, wverdict = nil,
	ws = {}, wsn = 0, wsv = nil, wsab = { at = 0, rt = 0, ap = 0, rp = 0 } }

local function ff_key(dis)
	return ntop(dis_ipdst(dis)) .. ":" .. dis.tcp.th_dport .. ">" .. ntop(dis_ipsrc(dis)) .. ":" .. dis.tcp.th_sport
end

local function ff_pair(dis)
	return ntop(dis_ipdst(dis)) .. ">" .. ntop(dis_ipsrc(dis))
end

local function ff_dev(ip)
	local d = FFW.dev[ip]
	if not d then
		d = { watched = 0, answered = 0, reset = 0, retried = 0, recovered = 0 }
		FFW.dev[ip] = d
	end
	return d
end

local function ff_stat(file)
	pcall(writefile, file, FFW.watched .. " " .. FFW.answered .. " " .. FFW.reset .. " " .. FFW.recovered .. " " ..
		FFW.synacks .. " " .. FFW.followed .. " " .. (FFW.cutoff and 1 or 0) .. "\n")
	local out = ""
	for ip, d in pairs(FFW.dev) do
		out = out .. ip .. " " .. d.watched .. " " .. d.answered .. " " .. d.reset .. " " .. d.retried .. " " .. d.recovered .. "\n"
	end
	pcall(writefile, FFW.devfile or "/tmp/zapret2-fastfail.dev", out)
end

local function ff_ab(st, answered)
	if st.arm == nil or FFW.wverdict then return end
	local ab = FFW.ab
	if st.arm then
		if answered then ab.at = ab.at + 1 else ab.rt = ab.rt + 1 end
	else
		if answered then ab.ap = ab.ap + 1 else ab.rp = ab.rp + 1 end
	end
	local half = math.max(1, math.floor((FFW.abmax or 40) / 2))
	if ab.at + ab.rt >= half and ab.ap + ab.rp >= half then
		local with, without = ab.at / (ab.at + ab.rt), ab.ap / (ab.ap + ab.rp)
		FFW.wverdict = (with > 0 and with - without >= 0.15) and "on" or "off"
		pcall(writefile, FFW.wfile or "/tmp/zapret2-fastfail.win", FFW.wverdict .. " " .. ab.at .. " " .. (ab.at + ab.rt) .. " " .. ab.ap .. " " .. (ab.ap + ab.rp) .. "\n")
	end
	pcall(writefile, FFW.abstat or "/tmp/zapret2-fastfail.ab", FFW.abn .. " " .. ab.at .. " " .. ab.rt .. " " .. ab.ap .. " " .. ab.rp .. " " .. (FFW.wverdict or "test") .. "\n")
end

-- Bounded observations per arm. A quiet connection may have buffered enough.
local function ff_arm()
	return { early = {}, late = {}, short = 0, quiet = 0, gaps = 0 }
end
local fixed, plain = ff_arm(), ff_arm()
local function median(values)
	if #values == 0 then return 0 end
	local v = {}
	for i,x in ipairs(values) do v[i] = x end
	table.sort(v)
	return math.floor((v[math.ceil(#v/2)] + v[math.floor(#v/2)+1]) / 2)
end

local function ff_wsfile()
	local a = FFW.wsab
	local line = table.concat({ FFW.wsv or "test", a.at, a.at+a.rt, a.ap, a.ap+a.rp,
		math.floor(median(fixed.early)/1024), #fixed.early, math.floor(median(plain.early)/1024), #plain.early }, " ")
	for _,v in ipairs({fixed, plain}) do
		line = line .. " " .. table.concat({math.floor(median(v.late)/1024), #v.late, v.short, v.quiet, v.gaps}, " ")
	end
	pcall(writefile, FFW.wsstat or "/tmp/zapret2-fastfail.wsab", line .. "\n")
	if FFW.wsv then pcall(writefile, FFW.wsfile or "/tmp/zapret2-fastfail.ws", line .. "\n") end
end

local function ff_wsverdict()
	local a, need = FFW.wsab, FFW.wsneed or 10
	if FFW.wsv or #fixed.early < need or #plain.early < need then return end
	local ans_s = a.at / math.max(1, a.at + a.rt)
	local ans_p = a.ap / math.max(1, a.ap + a.rp)
	local fs, ps = median(fixed.early), median(plain.early)
	local better = fs > 0 and fs >= ps * 1.25
	if #fixed.late >= 5 and #plain.late >= 5 then
		local fl, pl = median(fixed.late), median(plain.late)
		better = (better and fl >= pl * 0.9) or (fs >= ps * 0.9 and fl > pl * 1.25)
		if fixed.gaps / #fixed.late > plain.gaps / #plain.late + 0.15 then better = false end
	end
	FFW.wsv = (better and ans_s >= ans_p - 0.15) and "on" or "off"
end

local function ff_wsab(key, answered)
	local w = FFW.ws[key]
	if not w or not w.test or w.counted or FFW.wsv then return end
	w.counted = true
	local a = FFW.wsab
	if w.fixer then
		if answered then a.at = a.at + 1 else a.rt = a.rt + 1 end
	else
		if answered then a.ap = a.ap + 1 else a.rp = a.rp + 1 end
	end
	ff_wsfile()
end

function ff_wsbytes(name, data)
	local w = FFW.ws[data.key]
	if not w or not w.test or FFW.wsv or not w.ack or not w.sbase or w.id ~= data.id then return end
	local b = (w.ack - w.sbase) % 4294967296
	local arm = w.fixer and fixed or plain
	if b > 1073741824 or #arm.early >= 64 then return end
	if not data.late and not w.closed then
		w.early = b
		timer_set("ffl_" .. data.key, "ff_wsbytes", 22000, true, { key=data.key, id=w.id, late=true })
		return
	end
	w.test = false
	if w.closed and b < 131072 then
		arm.short = arm.short + 1
	else
		table.insert(arm.early, w.early or b)
		if data.late and w.early and not w.closed then
			if b > w.early then
				table.insert(arm.late, b - w.early)
				if w.gap then arm.gaps = arm.gaps + 1 end
			else arm.quiet = arm.quiet + 1 end
		end
	end
	ff_wsverdict()
	ff_wsfile()
end

function ff_wssweep(name, data)
	local now = os.time()
	for k, w in pairs(FFW.ws) do if now - (w.last or 0) > 300 then FFW.ws[k] = nil end end
	timer_set("ffws", "ff_wssweep", 60000, true, {})
end

function ff_timer(name, data)
	local st = FFW.conn[data.key]
	if not st or st.answered or st.done or FFW.cutoff then return end
	st.done = true
	ff_ab(st, false)
	ff_wsab(data.key, false)
	FFW.reset = FFW.reset + 1
	-- Bind a retry to a new handshake, never to an older parallel socket.
	local pending = FFW.last[st.pair] or {}
	local now = os.time()
	while #pending > 0 and now - pending[1] > 3 do table.remove(pending, 1) end
	pending[#pending + 1] = now
	FFW.last[st.pair] = pending
	ff_dev(st.dev).reset = ff_dev(st.dev).reset + 1
	DLOG("ff_watch: the ClientHello was acknowledged, no answer, reset: " .. data.key)
	rawsend_dissect(st.to_client, st.rawsend)
	if FFW.reset >= (FFW.cutmax or 20) and FFW.recovered == 0 then
		FFW.cutoff = true
		DLOG("ff_watch: " .. FFW.reset .. " handshakes ended and no repeat got an answer: off for this run")
	end
	ff_stat(st.stat)
end

FFW.syn = FFW.syn or {}
FFW.sreset = FFW.sreset or 0
FFW.srec = FFW.srec or 0
FFW.slast = FFW.slast or {}

local function ff_synfile()
	pcall(writefile, FFW.synfile or "/tmp/zapret2-fastfail.syn", FFW.sreset .. " " .. FFW.srec .. " " .. (FFW.synoff and 1 or 0) .. "\n")
end

function ff_syngc(name, data)
	FFW.syn[data.key] = nil
end

function ff_syntimer(name, data)
	local st = FFW.syn[data.key]
	if not st or st.answered or st.done or FFW.synoff then return end
	if FFW.synacks < 3 then return end
	st.done = true
	FFW.sreset = FFW.sreset + 1
	FFW.slast[st.dev] = os.time()
	DLOG("ff_watch: no SYN+ACK, refused for the device: " .. data.key)
	rawsend_dissect(st.to_client, st.rawsend)
	if FFW.sreset >= 20 and FFW.srec == 0 then
		FFW.synoff = true
		DLOG("ff_watch: 20 silent SYNs refused and no device got data after one: off for this run")
	end
	ff_synfile()
end

function ff_gc(name, data)
	local st = FFW.conn[data.key]
	local pending = st and FFW.last[st.pair]
	if pending and os.time() - pending[#pending] > 3 then FFW.last[st.pair] = nil end
	FFW.conn[data.key] = nil
	FFW.win[data.key] = nil
end

local function ff_ip4(s)
	local a, b, c, d = string.match(s or "", "^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
	if not a then return nil end
	return ((tonumber(a) * 256 + tonumber(b)) * 256 + tonumber(c)) * 256 + tonumber(d)
end
local function ff_innets(ip, list)
	if FFW.wnetsrc ~= list then
		FFW.wnets = {}; FFW.wnetsrc = list
		for net in string.gmatch(list, "[^,]+") do
			local a, n = string.match(net, "^([%d%.]+)/(%d+)$")
			if not a then a = net; n = "32" end
			local v, bits = ff_ip4(a), tonumber(n)
			if v and bits and bits >= 0 and bits <= 32 then
				local size = 2 ^ (32 - bits)
				local lo = math.floor(v / size) * size
				table.insert(FFW.wnets, { lo = lo, hi = lo + size - 1 })
			end
		end
	end
	local v = ff_ip4(ip)
	if not v then return false end
	for _, r in ipairs(FFW.wnets) do if v >= r.lo and v <= r.hi then return true end end
	return false
end

-- Observe ACK progress on packets already queued for window correction.
-- A fast initial burst, short clip or idle player must not count as a plateau.
local recent = {}
local function ff_rate(r, ack, now)
	local delta = (ack - r.ack) % 4294967296
	if delta == 0 or delta >= 2147483648 then return end
	local gap = now - r.last
	r.last, r.ack = now, ack
	if gap < 0 or gap >= 3 then
		r.start, r.bytes, r.samples = now, 0, 0
		return
	end
	r.bytes = r.bytes + delta
	local elapsed = now - r.start
	if elapsed < 8 then return end
	local rate = math.floor(r.bytes / elapsed)
	r.start, r.bytes = now, 0
	if rate < 250000 or rate > 625000 then
		r.samples = 0
		return
	end
	if r.samples == 0 or math.abs(rate - r.mean) > r.mean * 0.15 then
		r.samples, r.mean = 1, rate
		return
	end
	r.samples = r.samples + 1
	r.mean = math.floor((r.mean * 3 + rate) / 4)
	if r.samples < 4 or now < (r.nextReport or 0) then return end
	r.nextReport = now + 300
	local row = string.format("%d %s %s %d", now, r.client, r.server, r.mean)
	local rows, keep = {row}, {{client=r.client, at=now, row=row}}
	for _, entry in ipairs(recent) do
		if entry.client ~= r.client and now - entry.at < 90 and #rows < 16 then
			rows[#rows + 1], keep[#keep + 1] = entry.row, entry
		end
	end
	recent = keep
	pcall(writefile, "/tmp/zapret2-fastfail.rate", table.concat(rows, "\n") .. "\n")
end

local function ff_win(desync)
	local dis = desync.dis
	local win = tonumber(desync.arg.win)
	if not win then return end
	local key = ntop(dis_ipsrc(dis)) .. ":" .. dis.tcp.th_sport .. ">" .. ntop(dis_ipdst(dis)) .. ":" .. dis.tcp.th_dport
	local flags = dis.tcp.th_flags
	local syn = bitand(flags, TH_SYN) ~= 0 and bitand(flags, TH_ACK) == 0
	local w = FFW.ws[key]
	if w and w.test and not FFW.wsv and not syn then
		local now = os.time()
		if bitand(flags, bitor(TH_FIN, TH_RST)) ~= 0 then w.closed = true end
		if w.early and now - w.last >= 3 and w.ack ~= dis.tcp.th_ack then w.gap = true end
		w.last = now
		if bitand(flags, TH_ACK) ~= 0 then w.ack = dis.tcp.th_ack end
	end
	if desync.track and desync.track.lua_state.ff_method then return end
	if desync.arg.winnets and not ff_innets(ntop(dis_ipdst(dis)), desync.arg.winnets) then return end
	if desync.arg.wfile then FFW.wfile = desync.arg.wfile end
	if desync.arg.abstat then FFW.abstat = desync.arg.abstat end
	FFW.abmax = tonumber(desync.arg.ab) or 40
	if desync.arg.wv == "on" or FFW.abmax == 0 then FFW.wverdict = FFW.wverdict or "on" end
	if syn and FFW.win[key] == nil then
		local arm
		if FFW.wverdict then arm = FFW.wverdict == "on" else FFW.abn = FFW.abn + 1; arm = (FFW.abn % 2 == 1) end
		FFW.win[key] = arm
		timer_set("ffg_" .. key, "ff_gc", 30000, true, { key = key })
		local ws = desync.arg.ws
		local i = find_tcp_option(dis.tcp.options, TCP_KIND_SCALE)
		if arm and ws and i and desync.track and wssize_fixer and wssize then
			if desync.arg.wsf then FFW.wsfile = desync.arg.wsf end
			if desync.arg.wsab then FFW.wsstat = desync.arg.wsab end
			FFW.wsneed = tonumber(desync.arg.wsn) or 10
			if ws == "on" or ws == "plain" then FFW.wsv = ws == "on" and "on" or "off" end
			local orig = u8(dis.tcp.options[i].data)
			local test = FFW.wsv == nil
			local s1
			if FFW.wsv then s1 = FFW.wsv == "on" else FFW.wsn = FFW.wsn + 1; s1 = (FFW.wsn % 2 == 1) end
			FFW.ws[key] = nil
			if test and orig > 6 then
				FFW.ws[key] = { fixer = s1, test = true, last = os.time(), id = FFW.wsn }
				if not FFW.wssweep then FFW.wssweep = true; timer_set("ffws", "ff_wssweep", 60000, true, {}) end
			end
			desync.track.lua_state.ff_method = s1 and "wssize_fixer" or "wssize"
			return
		end
	end
	if desync.arg.scaleonly or not FFW.win[key] then return end
	local st = FFW.conn[key]
	if st and st.answered then return end
	if bitand(flags, TH_SYN) ~= 0 then
		local i = find_tcp_option(dis.tcp.options, TCP_KIND_SCALE)
		if i then table.remove(dis.tcp.options, i) end
	end
	dis.tcp.th_win = win
	return VERDICT_MODIFY
end

local function ff_syn(desync)
	local ms = tonumber(desync.arg.syn)
	if not ms or FFW.synoff then return end
	local dis = desync.dis
	local flags = dis.tcp.th_flags
	if bitand(flags, TH_SYN) == 0 or bitand(flags, TH_ACK) ~= 0 then return end
	if desync.arg.synnets and not ff_innets(ntop(dis_ipdst(dis)), desync.arg.synnets) then return end
	local key = ntop(dis_ipsrc(dis)) .. ":" .. dis.tcp.th_sport .. ">" .. ntop(dis_ipdst(dis)) .. ":" .. dis.tcp.th_dport
	local st = FFW.syn[key]
	if st then
		if st.done and not st.answered then rawsend_dissect(st.to_client, st.rawsend) end
		return
	end
	if desync.arg.synf then FFW.synfile = desync.arg.synf end
	local r = deepcopy(dis)
	dis_reverse(r)
	r.payload = ""
	r.tcp.th_flags = bitor(TH_RST, TH_ACK)
	r.tcp.th_seq = 0
	r.tcp.th_ack = u32add(dis.tcp.th_seq, 1)
	r.tcp.options = {}
	FFW.syn[key] = { to_client = r, answered = false, done = false, dev = ntop(dis_ipsrc(dis)), rawsend = { fwmark = desync.fwmark } }
	timer_set("ffs_" .. key, "ff_syntimer", ms, true, { key = key })
	timer_set("ffh_" .. key, "ff_syngc", math.max(30000, ms + 10000), true, { key = key })
end

-- Separate instance: stock cutoff must never disable the reply watcher.
function ff_window(ctx, desync)
	if not desync.outgoing or not desync.track then return end
	local method = desync.track.lua_state.ff_method
	if method == "wssize_fixer" then return wssize_fixer(ctx, desync) end
	if method == "wssize" then return wssize(ctx, desync) end
end

-- Observe ACKs independently of which (if any) window rewrite ran.
local function ff_observe(desync)
	if not desync.track or desync.arg.rate == "off" then return end
	local state, dis = desync.track.lua_state, desync.dis
	local flags = dis.tcp.th_flags
	if bitand(flags, TH_SYN) ~= 0 then
		if not state.ff_rate and (state.ff_method == "wssize_fixer" or
			(desync.arg.ratenets and ff_innets(ntop(dis_ipdst(dis)), desync.arg.ratenets))) then
			state.ff_rate = { client=ntop(dis_ipsrc(dis)), server=ntop(dis_ipdst(dis)), bytes=0, samples=0 }
		end
		return
	end
	local r = state.ff_rate
	if not r or bitand(flags, TH_ACK) == 0 then return end
	local now = os.time()
	if not r.ack then
		r.ack, r.last, r.start = dis.tcp.th_ack, now, now
	else
		ff_rate(r, dis.tcp.th_ack, now)
	end
end

function ff_watch(ctx, desync)
	local dis = desync.dis
	if not dis.tcp then return end
	local flags = dis.tcp.th_flags
	if bitand(flags, TH_RST) ~= 0 or bitand(flags, TH_FIN) ~= 0 then
		local key = desync.outgoing and
			(ntop(dis_ipsrc(dis)) .. ":" .. dis.tcp.th_sport .. ">" .. ntop(dis_ipdst(dis)) .. ":" .. dis.tcp.th_dport) or ff_key(dis)
		-- A closing FIN can carry the first response or the final download ACK.
		local fin = bitand(flags, TH_RST) == 0
		local response = fin and not desync.outgoing and #dis.payload > 0
		if not response and FFW.conn[key] then FFW.conn[key].done = true end
		if FFW.syn[key] then FFW.syn[key].answered = true end
		if FFW.ws[key] then FFW.ws[key].closed = true end
		if fin and desync.outgoing then ff_win(desync) end
		if not response then return end
	end
	if desync.outgoing then
		ff_syn(desync)
		local verdict = ff_win(desync)
		ff_observe(desync)
		return verdict
	end
	local stat = desync.arg.stat or "/tmp/zapret2-fastfail.stat"
	if desync.arg.dev then FFW.devfile = desync.arg.dev end
	if desync.arg.cutmax then FFW.cutmax = tonumber(desync.arg.cutmax) end
	local key = ff_key(dis)
	if bitand(flags, TH_SYN) ~= 0 then
		local sy = FFW.syn[key]
		if sy and bitand(flags, TH_ACK) ~= 0 then sy.answered = true end
		if bitand(flags, TH_ACK) == 0 or FFW.conn[key] then return end
		local r = deepcopy(dis)
		r.payload = ""
		r.tcp.th_flags = TH_RST
		r.tcp.th_seq = u32add(dis.tcp.th_seq, 1)
		r.tcp.th_ack = 0
		r.tcp.options = {}
		local dev = ntop(dis_ipdst(dis))
		local w = FFW.ws[key]
		if w then w.sbase = u32add(dis.tcp.th_seq, 1) end
		FFW.conn[key] = { to_client = r, base = dis.tcp.th_ack, acked = false, answered = false, done = false,
			followed = false, pair = ff_pair(dis), dev = dev, stat = stat, rawsend = { fwmark = desync.fwmark }, arm = FFW.win[key] }
		FFW.synacks = FFW.synacks + 1
		local st = FFW.conn[key]
		local pending = FFW.last[st.pair]
		if pending then
			local now = os.time()
			while #pending > 0 and now - pending[1] > 3 do table.remove(pending, 1) end
			if #pending > 0 and pending[1] <= now then
				st.retry = table.remove(pending, 1)
				ff_dev(dev).retried = ff_dev(dev).retried + 1
			end
			if #pending == 0 then FFW.last[st.pair] = nil end
		end
		timer_set("ffg_" .. key, "ff_gc", 30000, true, { key = key })
		ff_stat(stat)
		return
	end
	local st = FFW.conn[key]
	if not st or st.answered or st.done then return end
	if not st.followed then
		st.followed = true
		FFW.followed = FFW.followed + 1
	end
	if #dis.payload > 0 then
		st.answered = true
		ff_ab(st, true)
		local w = FFW.ws[key]
		if w and w.test and not FFW.wsv then
			ff_wsab(key, true)
			timer_set("ffb_" .. key, "ff_wsbytes", 8000, true, { key = key, id = w.id })
		end
		FFW.answered = FFW.answered + 1
		ff_dev(st.dev).answered = ff_dev(st.dev).answered + 1
		local sl = FFW.slast[st.dev]
		if sl then
			if os.time() - sl <= 4 then FFW.srec = FFW.srec + 1; ff_synfile() end
			FFW.slast[st.dev] = nil
		end
		if st.retry and os.time() - st.retry <= 10 then
			FFW.recovered = FFW.recovered + 1
			ff_dev(st.dev).recovered = ff_dev(st.dev).recovered + 1
		end
		ff_stat(stat)
	elseif desync.arg.cut ~= "off" and not st.acked and bitand(flags, TH_ACK) ~= 0 and dis.tcp.th_ack ~= st.base then
		st.acked = true
		FFW.watched = FFW.watched + 1
		ff_dev(st.dev).watched = ff_dev(st.dev).watched + 1
		timer_set("ffw_" .. key, "ff_timer", tonumber(desync.arg.t) or 1500, true, { key = key })
		ff_stat(stat)
	end
end
