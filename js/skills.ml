(** The [skills] namespace of the npm package. *)

let skill (guide : Guides.t) =
  Json.record
    [
      ("name", Json.text guide.name);
      ("description", Json.text guide.description);
      ("content", Json.text guide.content);
    ]

let soulsSkills = Json.list skill Guides.all
let listSoulsSkills () = Json.of_array (Array.copy (Json.to_array soulsSkills))

let getSoulsSkillByName name =
  Codec.nullable Fun.id
    (List.find_opt (fun skill -> Json.get skill "name" = Json.text name) (Json.items soulsSkills))

let defineSoulsSkill (skill : Json.t) = skill
let named = getSoulsSkillByName
let observeBehaviorWellSkill = named "observe-behavior-well"
let recordAndSettleTracesSkill = named "record-and-settle-traces"
let runMaintenancePassSkill = named "run-maintenance-pass"
let produceTraitProposalsFromEvidenceSkill = named "produce-trait-proposals-from-evidence"
let judgeConsolidationVersusPromotionSkill = named "judge-consolidation-versus-promotion"
let executeLevelUpPlanSkill = named "execute-level-up-plan"
let bootstrapNewSoulSkill = named "bootstrap-new-soul"
let detectAndFixRegressionSkill = named "detect-and-fix-regression"
let reviewSoulHealthSkill = named "review-soul-health"
