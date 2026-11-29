-- Fixture in the shape of ATT's Skill Level Requirements export (hand-written, not ATT content).
local recipeDB = RecipeDBConditional;

-- Alchemy
for spellID,learnedAt in pairs({
	[1] = 0,	-- Alchemy (Apprentice)
	[100] = 25,	-- Trainer Elixir
	[101] = 30,	-- Auto Potion
	[102] = 40,	-- Specialist Elixir
	[103] = 50,	-- Vendor Potion
	[104] = 55,	-- Quest Potion
	[105] = 60,	-- World Potion
	[106] = 65,	-- City Potion
	[107] = 70,	-- Dungeon Potion
	[108] = 72,	-- Holiday Potion
	[109] = 74,	-- Future Potion
	[110] = 75,	-- Off Line Potion
	[111] = 80,	-- Twin Elixir
	[112] = 85,	-- Twin Elixir
	[113] = 86,	-- Cave Potion
	[114] = 87,	-- Reputation Potion
	[115] = 88,	-- Currency Potion
	[116] = 89,	-- Wrong Side Potion
	[117] = 90,	-- Drop Potion
	[118] = 91,	-- Open Zone Potion
	[119] = 92,	-- Referenced Potion
	[120] = 93,	-- Raid Potion
}) do end

-- Blacksmithing
for spellID,learnedAt in pairs({
	[200] = 80,	-- Smith Plans
	[201] = 90,	-- Smith Future Plans
}) do end

-- Herbalism
for spellID,learnedAt in pairs({
	[400] = 0,	-- Find Things
}) do end

-- Cooking
for spellID,learnedAt in pairs({
	[300] = 10,	-- Cooking Stew
	[301] = 20,	-- Quest Stew
}) do end

-- Jewelcrafting
for spellID,learnedAt in pairs({
	[500] = 10,	-- Not A Profession Here
}) do end
