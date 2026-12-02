PKL = PKL or { tcp = 0, quic = 0, names = {}, nn = 0, at = 0 }

local function pk_write()
	local out = PKL.tcp .. " " .. PKL.quic .. "\n"
	for h, c in pairs(PKL.names) do
		out = out .. c .. " " .. h .. "\n"
	end
	pcall(writefile, PKL.file or "/tmp/zapret2-pkill.stat", out)
end

function pk_kill(ctx, desync)
	direction_cutoff_opposite(ctx, desync)
	if not (direction_check(desync) and payload_check(desync)) then return end
	if desync.arg.stat then PKL.file = desync.arg.stat end
	local dis = desync.dis
	if replay_first(desync) then
		if dis.tcp then
			PKL.tcp = PKL.tcp + 1
			local r = deepcopy(dis)
			dis_reverse(r)
			r.payload = ""
			r.tcp.th_flags = bitor(TH_RST, TH_ACK)
			r.tcp.th_seq = dis.tcp.th_ack
			r.tcp.th_ack = u32add(dis.tcp.th_seq, #dis.payload)
			r.tcp.options = {}
			rawsend_dissect(r, { fwmark = desync.fwmark })
		else
			PKL.quic = PKL.quic + 1
		end
		local h = desync.track and desync.track.hostname
		if h and (PKL.names[h] or PKL.nn < 200) then
			if not PKL.names[h] then PKL.nn = PKL.nn + 1 end
			PKL.names[h] = (PKL.names[h] or 0) + 1
		end
		local now = os.time()
		if now ~= PKL.at then
			PKL.at = now
			pk_write()
		end
	end
	return VERDICT_DROP
end
