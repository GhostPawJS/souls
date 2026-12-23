/** The `skills` namespace: workflow guides. */

declare const bootstrapNewSoulSkill: {
	name: string;
	description: string;
	content: string;
};

declare const detectAndFixRegressionSkill: {
	name: string;
	description: string;
	content: string;
};

declare const executeLevelUpPlanSkill: {
	name: string;
	description: string;
	content: string;
};

declare const judgeConsolidationVersusPromotionSkill: {
	name: string;
	description: string;
	content: string;
};

declare const observeBehaviorWellSkill: {
	name: string;
	description: string;
	content: string;
};

declare const produceTraitProposalsFromEvidenceSkill: {
	name: string;
	description: string;
	content: string;
};

declare const recordAndSettleTracesSkill: {
	name: string;
	description: string;
	content: string;
};

declare const reviewSoulHealthSkill: {
	name: string;
	description: string;
	content: string;
};

declare const runMaintenancePassSkill: {
	name: string;
	description: string;
	content: string;
};

declare const soulsSkills: {
	name: string;
	description: string;
	content: string;
}[];

declare function getSoulsSkillByName(name: string): {
	name: string;
	description: string;
	content: string;
} | null;

declare function listSoulsSkills(): {
	name: string;
	description: string;
	content: string;
}[];

interface SoulsSkill {
	name: string;
	description: string;
	content: string;
}

type SoulsSkillRegistry = readonly SoulsSkill[];

declare function defineSoulsSkill<TSkill extends SoulsSkill>(skill: TSkill): TSkill;

export {
	bootstrapNewSoulSkill,
	defineSoulsSkill,
	detectAndFixRegressionSkill,
	executeLevelUpPlanSkill,
	getSoulsSkillByName,
	judgeConsolidationVersusPromotionSkill,
	listSoulsSkills,
	observeBehaviorWellSkill,
	produceTraitProposalsFromEvidenceSkill,
	recordAndSettleTracesSkill,
	reviewSoulHealthSkill,
	runMaintenancePassSkill,
	soulsSkills,
};
export type { SoulsSkill, SoulsSkillRegistry };
