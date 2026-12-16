import { spawn } from "node:child_process";
import { createInterface } from "node:readline";

export interface Player {
	level: number;
	can_salvage: boolean;
	orbs: { transmutation: number; augmentation: number; regal: number; exalted: number };
}

export interface Request {
	item: string;
	worn: string;
	profile: unknown;
	player: Player;
}

export interface Verdict {
	action: string;
	reason: string;
	name: string;
	score: number;
	worn_score: number;
	good_stats: string[];
	orb_tip: string;
}

/** Runs the Roc program in the background and asks it one question at a time. */
export function startBrain(programPath: string) {
	const program = spawn(programPath, { stdio: ["pipe", "pipe", "inherit"], windowsHide: true });
	const replies = createInterface({ input: program.stdout })[Symbol.asyncIterator]();
	let previous: Promise<unknown> = Promise.resolve();

	const ask = async (request: Request): Promise<Verdict> => {
		program.stdin.write(`${JSON.stringify(request)}\n`);
		const reply = await replies.next();
		if (reply.done) throw new Error("The scoring program stopped.");
		return JSON.parse(reply.value);
	};

	return {
		ask(request: Request): Promise<Verdict> {
			const answer = previous.then(() => ask(request));
			previous = answer.catch(() => undefined);
			return answer;
		},
		stop: () => program.kill(),
	};
}
