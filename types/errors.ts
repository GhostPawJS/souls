/** The error classes, also exported as the `errors` namespace. */

declare class SoulsError extends Error {
	name: string;
}

declare class SoulsNotFoundError extends SoulsError {
	name: string;
}

declare class SoulsValidationError extends SoulsError {
	name: string;
}

declare class SoulsStateError extends SoulsError {
	name: string;
}

declare class SoulsConflictError extends SoulsStateError {
	name: string;
}

declare function isSoulsError(value: unknown): value is SoulsError;

export {
	SoulsConflictError,
	SoulsError,
	SoulsNotFoundError,
	SoulsStateError,
	SoulsValidationError,
	isSoulsError,
};
