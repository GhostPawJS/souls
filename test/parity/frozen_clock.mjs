const D = Date;
globalThis.Date = class extends D {
	constructor(...a) {
		super(...(a.length ? a : [Date.now()]));
	}
};
Date.now = () => Number(process.env.SOULS_TEST_NOW);
