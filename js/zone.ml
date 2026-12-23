(** Time zones by name, as the JavaScript engine knows them. *)

type t

(** The zone of this process. *)
let host : unit -> t = [%mel.raw "() => undefined"]

(** The zone of this name, if there is one. *)
let named : string -> t option =
  [%mel.raw
    {|(() => {
	let latest, zone;
	return name => {
		if (name !== latest) {
			try {
				zone = new Intl.DateTimeFormat('en-US', {
					timeZone: name, hourCycle: 'h23', era: 'short', year: 'numeric', month: 'numeric',
					day: 'numeric', hour: 'numeric', minute: 'numeric', second: 'numeric',
				});
			} catch {
				zone = undefined;
			}
			latest = name;
		}
		return zone;
	};
})()|}]

(** Milliseconds local time is ahead of UTC at an instant. *)
let offset : t -> float -> float =
  [%mel.raw
    {|(zone, time) => {
	const second = Math.floor(time / 1000) * 1000;
	if (zone === undefined) {
		const date = new Date(second);
		const local = new Date(0);
		local.setUTCFullYear(date.getFullYear(), date.getMonth(), date.getDate());
		local.setUTCHours(date.getHours(), date.getMinutes(), date.getSeconds());
		return local.getTime() - second;
	}
	const at = {};
	for (const { type, value } of zone.formatToParts(second)) at[type] = value;
	const local = new Date(0);
	local.setUTCFullYear(at.era === 'BC' ? 1 - at.year : at.year, at.month - 1, at.day);
	local.setUTCHours(at.hour, at.minute, at.second);
	return local.getTime() - second;
}|}]
