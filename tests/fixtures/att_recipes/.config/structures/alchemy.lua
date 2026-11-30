-- Hand-written fixture in the shape of ATT's profession structures (not ATT content).
ALCHEMY_RECIPES = {
	APPRENTICE = {
		r(1, {	-- Alchemy (Apprentice)
			lvl = 5,
			rank = 1,
		}),
		filter(CONSUMABLES, {
			r(100),	-- Trainer Elixir
			r(101),	-- Auto Potion
		}),
	};
	SPECIALIST = {
		r(102),	-- Specialist Elixir
	};
	COMMON = {
		i(5019),	-- Recipe: Referenced Potion (RECIPE!)
	};
};
