// Elabrava status for Amp: reports Amp's state to Elabrava with the program
// status protocol (OSC 7501), from Amp's plugin events
// (https://ampcode.com/manual/plugin-api):
//
//   session.start                       idle
//   agent.start                         working
//   agent.end with status done          done
//   agent.end with status error         error
//   agent.end with status cancelled     idle (the person stopped the turn)
//   the plugin stops (onDispose)        clear
//
// Amp has no event for a permission prompt or a question, so blocked never
// comes. The plugin never handles tool.call, so it cannot hold, change or
// reject a tool, and it never waits for a report: each runs after the one
// before it, in the background.
//
// Each report runs integrations/amp/elabrava-status.sh with Bun.spawn and an
// argument list, not through a shell, as the docs do not say whether `$`
// quotes what a template puts in. Copy this file into
// ~/.config/amp/plugins/; the script stays in the clone at
// ~/.local/share/elabrava, or where ELABRAVA_AMP_SCRIPT names it.
import type { PluginAPI } from '@ampcode/plugin'

export const description = 'Reports the agent\'s state to the Elabrava terminal: working, done, error and idle'

const script =
	process.env.ELABRAVA_AMP_SCRIPT ??
	`${process.env.HOME ?? ''}/.local/share/elabrava/integrations/amp/elabrava-status.sh`

export default function (amp: PluginAPI) {
	// An orb or a runner is another machine, with no tab of this terminal.
	if (amp.system.executor.kind !== 'local') return

	const root = amp.system.workspaceRoot
	const folder = root ? amp.helpers.filePathFromURI(root) : process.cwd()
	let thread = ''
	let reported = false
	let queue: Promise<unknown> = Promise.resolve()

	const report = (state: string) => {
		reported = true
		queue = queue.then(async () => {
			try {
				const run = Bun.spawn([script, state, thread, folder], {
					stdin: 'ignore',
					stdout: 'ignore',
					stderr: 'ignore',
					timeout: 5000,
				})
				await run.exited
			} catch {
				// no script, no jq: Amp goes on without a report
			}
		})
	}

	amp.on('session.start', (event) => {
		thread = event.thread.id
		report('idle')
	})

	amp.on('agent.start', (event) => {
		thread = event.thread.id
		report('working')
		return {}
	})

	amp.on('agent.end', (event) => {
		thread = event.thread.id
		report(event.status === 'cancelled' ? 'idle' : event.status)
	})

	amp.onDispose(async () => {
		// a plugin that never reported clears nothing, as for `amp plugins list`
		if (!reported) return
		report('clear')
		await queue
	})
}
