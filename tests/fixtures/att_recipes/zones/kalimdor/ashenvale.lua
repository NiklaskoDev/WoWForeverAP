maproot(MAP.KALIMDOR, MAP.ASHENVALE, {
	groups = {
		n(VENDORS, {
			n(30, {	-- Alliance Vendor
				races = ALLIANCE_ONLY,
				groups = {
					i(5018),	-- Recipe: Open Zone Potion (RECIPE!)
				},
			}),
			n(31, {	-- Anyone Vendor
				groups = {
					i(5018),	-- Recipe: Open Zone Potion (RECIPE!)
				},
			}),
		}),
	},
});
