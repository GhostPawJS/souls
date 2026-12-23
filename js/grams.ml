(** The set of trigrams of a text: every three neighbouring UTF-16 units, sorted. They need 48 bits,
    so they may be compared, but not calculated with. *)

type t = int array

(** In lower case, with single spaces, and two spaces around it. *)
let of_text : string -> t =
  [%mel.raw
    {|text => {
	const padded = `  ${text.toLowerCase().replace(/\s+/g, ' ').trim()}  `;
	const grams = new Float64Array(padded.length - 2);
	for (let at = 0; at < grams.length; at++)
		grams[at] =
			padded.charCodeAt(at) * 0x100000000 +
			padded.charCodeAt(at + 1) * 0x10000 +
			padded.charCodeAt(at + 2);
	grams.sort();
	let used = 0;
	for (let at = 0; at < grams.length; at++)
		if (used === 0 || grams[used - 1] !== grams[at]) grams[used++] = grams[at];
	return grams.subarray(0, used);
}|}]
