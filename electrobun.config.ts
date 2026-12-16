import type { ElectrobunConfig } from "electrobun";

const platform = { bundleCEF: false, bundleWGPU: true };

export default {
	app: {
		name: "nevermore",
		identifier: "io.github.han-tyumi.nevermore",
		version: "0.0.1",
	},
	build: {
		mainProcess: "bun",
		bun: { entrypoint: "src/main.tsx" },
		copy: {
			"dist/verdict.exe": "verdict.exe",
			"profiles/blood-mage.json": "profiles/blood-mage.json",
		},
		mac: platform,
		linux: platform,
		win: platform,
	},
} satisfies ElectrobunConfig;
