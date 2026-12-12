-- dmangos: slash commands the server answers, sent as its dot commands (tools/forever/ui, the Forever patch).
-- /makgora [I Agree]: Hardcore's duel to the death with the target; /selffound [on|leave] (dmangos.world.gm.hardcore).
SLASH_MAKGORA1 = "/makgora";
SlashCmdList["MAKGORA"] = function(msg)
	SendChatMessage(".makgora " .. (msg or ""), "SAY");
end
SLASH_SELFFOUND1 = "/selffound";
SlashCmdList["SELFFOUND"] = function(msg)
	SendChatMessage(".selffound " .. (msg or ""), "SAY");
end
