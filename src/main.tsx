import { join } from "node:path";
import { GlobalShortcut, PATHS, Screen, Utils } from "electrobun/main";
import { createUIWindow, For, live, Show, signal } from "electrobun/main/ui";
import { type Player, startBrain, type Verdict } from "./brain";

const JUDGE_SHORTCUT = "Control+Alt+D";
const WEAR_SHORTCUT = "Control+Alt+W";
const WIDTH = 340;
const HEIGHT = 230;
const MARGIN = 24;
const VISIBLE_MILLISECONDS = 8000;

const appFolder = join(PATHS.RESOURCES_FOLDER, "app");
const profile: unknown = await Bun.file(join(appFolder, "profiles/blood-mage.json")).json();
const brain = startBrain(join(appFolder, "verdict.exe"));

// Placeholder until these are read from the game log and the orb stacks.
const player: Player = {
	level: 8,
	can_salvage: false,
	orbs: { transmutation: 0, augmentation: 0, regal: 0, exalted: 0 },
};

const wornItems = new Map<string, string>();
const [verdict, setVerdict] = signal<Verdict | undefined>(undefined);

const itemClass = (item: string) => item.match(/^Item Class: (.+)$/m)?.[1]?.trim() ?? "";

const css = `
	html, body { margin: 0; height: 100%; font: 14px system-ui; color: #f6e9df; }
	.panel { margin: 4px; padding: 14px 16px; border-radius: 10px; background: #17060aee; border: 1px solid #6b2a38;
	         display: flex; flex-direction: column; gap: 6px; }
	.action { font-size: 26px; font-weight: 700; }
	.Wear, .Keep { color: #cd5aff; } .Salvage { color: #46dc5f; } .Disenchant { color: #ffb400; }
	.Identify { color: #78b4ff; } .Stash { color: #14f0f0; } .Sell, .Unknown { color: #dcbfb3; }
	.name, .score { color: #dcbfb3; }
	.stat { color: #e39a63; } .tip { color: #78b4ff; font-weight: 700; }
`;

function Panel() {
	return (
		<Show when={live(() => verdict() !== undefined)}>
			<div class="panel">
				<div class={live(() => `action ${verdict()?.action ?? ""}`)}>{live(() => verdict()?.action ?? "")}</div>
				<div class="name">{live(() => verdict()?.name ?? "")}</div>
				<div>{live(() => verdict()?.reason ?? "")}</div>
				<For each={live(() => verdict()?.good_stats ?? [])}>{(stat) => <div class="stat">{stat}</div>}</For>
				<div class="score">
					{live(() => `Score ${verdict()?.score ?? 0}, yours ${verdict()?.worn_score ?? 0}`)}
				</div>
				<div class="tip">{live(() => verdict()?.orb_tip ?? "")}</div>
			</div>
		</Show>
	);
}

const { workArea } = Screen.getPrimaryDisplay();
const { window: overlay } = createUIWindow(
	{
		title: "Nevermore",
		x: workArea.x + workArea.width - WIDTH - MARGIN,
		y: workArea.y + MARGIN,
		width: WIDTH,
		height: HEIGHT,
		titleBarStyle: "hidden",
		transparent: true,
		alwaysOnTop: true,
		css,
	},
	Panel,
);
overlay.hide();

let hideTimer: ReturnType<typeof setTimeout> | undefined;

function show(next: Verdict) {
	setVerdict(next);
	overlay.showInactive();
	clearTimeout(hideTimer);
	hideTimer = setTimeout(() => overlay.hide(), VISIBLE_MILLISECONDS);
}

async function judgeCopiedItem() {
	const item = Utils.clipboardReadText() ?? "";
	const worn = wornItems.get(itemClass(item)) ?? "";
	const next = await brain.ask({ item, worn, profile, player });
	console.log(`[nevermore] ${next.action}: ${next.name} (${next.score} against ${next.worn_score})`);
	show(next);
}

function rememberCopiedItemAsWorn() {
	const item = Utils.clipboardReadText() ?? "";
	const wornClass = itemClass(item);
	if (!wornClass) return;
	wornItems.set(wornClass, item);
	console.log(`[nevermore] Now wearing a new item in ${wornClass}.`);
}

const registered = [
	GlobalShortcut.register(JUDGE_SHORTCUT, () => void judgeCopiedItem()),
	GlobalShortcut.register(WEAR_SHORTCUT, rememberCopiedItemAsWorn),
];
console.log(`[nevermore] Ready. Shortcuts registered: ${registered.join(", ")}.`);
