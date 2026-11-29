maproot(MAP.KALIMDOR, MAP.ORGRIMMAR, {
	groups = {
		n(VENDORS, {
			n(40, {	-- Horde Vendor
				races = HORDE_ONLY,
				groups = {
					i(5006),	-- Recipe: City Potion (RECIPE!)
				},
			}),
		}),
	},
});
