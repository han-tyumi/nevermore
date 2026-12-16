// @hutch cli=0.31.0 cottontail=0.7.3
const buildCore = ["roc", "build", "--opt=speed", "core/main.roc", "--output=dist/verdict.exe"];

export default {
	scripts: {
		install: ["hutch", "install", "--frozen-lockfile"],
		core: buildCore,
		dev: ["hutch", "electrobun", "dev"],
		build: ["hutch", "electrobun", "build", "--env=stable"],
	},
	electrobun: {
		version: "2.0.8",
	},
};
