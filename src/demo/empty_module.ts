export default {};

// The demo does not use file publication, CLI input, or trace hashing.
function unavailable(): never {
	throw new Error('Node built-ins are unavailable in the browser demo');
}

export {
	unavailable as createHash,
	unavailable as dirname,
	unavailable as join,
	unavailable as randomUUID,
	unavailable as readFileSync,
	unavailable as renameSync,
	unavailable as resolve,
	unavailable as statSync,
	unavailable as unlinkSync,
	unavailable as writeFileSync,
};
