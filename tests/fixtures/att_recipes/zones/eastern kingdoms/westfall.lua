maproot(MAP.EASTERN_KINGDOMS, MAP.WESTFALL, {
	groups = {
		n(ZONE_DROPS, {
			i(5017),	-- Recipe: Drop Potion (RECIPE!)
		}),
		n(RARES, {
			n(20, {	-- A Rare
				groups = {
					i(5017),	-- Recipe: Drop Potion (RECIPE!)
				},
			}),
		}),
		n(PROFESSIONS, {
			n(21, {	-- Trainer
				groups = ALCHEMY_RECIPES.APPRENTICE,
			}),
		}),
	},
});
