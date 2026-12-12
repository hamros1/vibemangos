-- dmangos: slash commands the server answers, sent as its dot commands (tools/forever/ui, the Forever patch).
-- /makgora [I Agree]: Hardcore's duel to the death with the target (dmangos.world.gm.hardcore).
SLASH_MAKGORA1 = "/makgora";
SlashCmdList["MAKGORA"] = function(msg)
	SendChatMessage(".makgora " .. (msg or ""), "SAY");
end
