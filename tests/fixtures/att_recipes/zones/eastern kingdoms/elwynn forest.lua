-- Hand-written fixture in ATT syntax.
maproot(MAP.EASTERN_KINGDOMS, MAP.ELWYNN_FOREST, {
	groups = {
		n(QUESTS, {
			q(1, {	-- A Quest With A Recipe
				groups = {
					i(5004),	-- Recipe: Quest Potion (RECIPE!)
				},
			}),
		}),
		n(VENDORS, {
			n(10, {	-- Alliance Vendor
				races = ALLIANCE_ONLY,
				groups = {
					i(5003, {	-- Recipe: Vendor Potion (RECIPE!)
						isLimited = true,
					}),
					i(5999),	-- a use effect, not a recipe
				},
			}),
			n(11, {	-- Wrong Side Vendor
				races = HORDE_ONLY,
				groups = {
					i(5016),	-- Recipe: Wrong Side Potion (RECIPE!)
				},
			}),
			n(12, {	-- Future Vendor
				timeline = { TIMELINE.CREATED_1_60_1 },
				groups = {
					i(5009),	-- Recipe: Future Potion (RECIPE!)
				},
			}),
			n(13, {	-- Reputation Vendor
				groups = {
					i(5014, {	-- Recipe: Reputation Potion (RECIPE!)
						minReputation = { 72, FRIENDLY },
					}),
					i(5015, {	-- Recipe: Currency Potion (RECIPE!)
						cost = { { "c", 515, 40 } },
					}),
				},
			}),
			n(14, {	-- Enchanter
				groups = ALCHEMY_RECIPES.COMMON,
			}),
			n(15, {	-- Twin Vendor
				groups = {
					i(5011),	-- Recipe: Twin Elixir (RECIPE!)
					i(5012),	-- Recipe: Twin Elixir (RECIPE!)
				},
			}),
		}),
	},
});
