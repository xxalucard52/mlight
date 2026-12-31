script_name("Infinite Run")
script_description("Infinite run with automatic activation")
script_author("checkdasound")

local mem = require "memory"

local original
function main()
	while true do
	wait(0)
		if isSampAvailable() then
			if original == nil then original = mem.getint8(0xB7CEE4) end
            mem.setint8(0xB7CEE4, 1)
		end
	end
end
function onExitScript(quitGame)
    if not quitGame and original ~= nil and mem.getint8(0xB7CEE4) == 1 then
        mem.setint8(0xB7CEE4, original)
    end
end