function z2l_tls_mod(ctx, desync)
	local a = desync.arg
	if not a.to or #a.to == 0 then
		error("z2l_tls_mod: no 'to' parameter")
	end
	local b = blob(desync, a.blob or "fake_default_tls")
	desync[a.to] = tls_mod(b, a.mods or "", a.reasm and desync.reasm_data or nil)
	return VERDICT_PASS
end
