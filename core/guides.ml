(** Workflow guides: prose shown by [skill <name>] and exported as [skills]. *)

type t = { name : string; description : string; content : string }

let observe_behavior_well =
  {
    name = "observe-behavior-well";
    description =
      "Deposit high-quality behavioral observations with correct source labels and tags.";
    content =
      {js|# Observe Behavior Well

Use this whenever you have evidence to deposit — after a session, delegation outcome, review cycle, or any behavioral signal worth preserving.

## Procedure

1. **Identify the exact behavioral pattern being observed.** Is it a concrete action, a missed action, a process failure, or a quality signal? Do not paraphrase into a general rule — preserve the specificity. Specific observations are indexable and clusterable. Generic ones collapse into noise that cannot drive meaningful trait refinement.

2. **Choose the source label** that accurately identifies the channel this observation comes from: "session", "delegation", "manual_review", "user_feedback", "retrospective", "monitoring", etc. Do not use "misc" or "unknown". Source diversity across shards is a crystallization gate condition.

3. **Choose 1–3 tags** that capture the topic domain: ["error_handling"], ["communication", "technical"], ["delegation", "docker"], etc. Tags enable scoped evidence queries. Reuse established tags where possible for clustering.

4. **Deposit the shard** using `observe_soul` with action=drop. Provide content (the specific observation), source (the channel label), soulIds (one or more attributed souls), and tags.

5. **Check the tool result.** If crystallizationTriggers is non-empty, note which souls have reached readiness. Do not immediately act on it — flag it for the next maintenance pass.

Record persistent dated facts and commitments with trace_soul; use traceIds when a behavioral shard interprets those facts. Review open and due traces with review_traces. Convergence requires three shards spanning two sources; readiness legacy restores the earlier gate.

## Notes

Sealed shards (sealed=true) are only visible after reveal. Use them when evidence should only surface after a specific milestone — task completion, session close, batch import.|js};
  }

let record_and_settle_traces =
  {
    name = "record-and-settle-traces";
    description =
      "Record persistent facts and commitments, cite them as evidence, and settle their lifecycle.";
    content =
      {js|# Record and Settle Traces

Record a trace for a dated fact, promise, belief, rule, decision, approval, or quest. Drop a shard for a behavioral observation interpreting what happened. A shard may cite traces through traceIds; this does not replace shard-to-trait citations.

| Usage | Mapping |
| --- | --- |
| Flat work list | Open trace tagged `quest`, owner = working soul. Due is optional: a parking lot needs no due date. Settle done with the honest outcome as the reason; abandon with dropped. Group a questline using `questline` plus a tag named for the line. Prerequisites/unlocks, repeatables, rewards, and due-claim delivery are not modeled; keep using questlog for scheduling and recurrence. |
| Promises | Tag `promise`, due set, owner = promiser, counterpart = promisee. Kept = settle done; broken and cancelled = settle dropped, with the reason saying which. The settle rate counts both broken and cancelled as not kept; it cannot distinguish cancellation from a broken promise. |
| Interaction or relationship journal | Event trace tagged `event`, optionally `note`, recorded with `--settled done` and an honest reason. Owner = writer, subject = the other soul. Long running relationship prose belongs in a series of event traces, not one ever-edited text field. |
| Beliefs | Tag `belief`, weight = certainty, source kind as a category tag (`explicit`, `observed`, `inferred`, `distilled`). Correct with a new trace using supersedes; forget with settle dropped and a reason. To merge beliefs, pass all parent ids in supersedes. Append-only logs map to recording without supersedes. |
| Approvals | One trace tagged `approval`, owner = Fox (approver), counterpart = approved soul. Settle done when granted, dropped when declined. This replaces keeping an approval in two stores. |
| Rules and decisions | Tag `rule` or `decision` on Fox's soul. |

### What traces do not replace

- Recurring dates.
- Scheduling and recurrence; keep using questlog.
- Due-claim delivery.
- Contact identities and channels.
- Procedures and skills.

1. Search review_traces with view search and query before recording duplicate facts; trace search offers the same ranked read.
2. Use trace_soul record with text and at least one souls link. Use settle: { as: "done", reason: "Delivered" } or CLI --settled done --reason "Delivered" to record a past event with record and settle revisions atomically. Set a category tag, optional dueAt, and optional weight between 0 and 1. Never include credentials.
3. Review due work with review_traces due. Use list, show, history, chain, changed, and stats for context. Keep the cursor returned by changed for the next read.
4. Close work using settle, as done or dropped, with a required reason. A second settlement conflicts. There is one closing verb.
5. Revise text, dates, weight, tags, or links with a reason; every change keeps an immutable snapshot. Unlink and untag require reasons. The final soul link cannot be removed; an owner is optional.
6. Correct a settled fact by recording a new trace with supersedes pointing to the old one. Chains have one successor per trace and no cycles. List and readiness use heads by default.
7. Cite facts from behavioral shards with observe_soul traceIds or trace_soul cite. Only open or done chain heads strengthen readiness. Readiness needs a converged cluster of at least three shards across two sources; readiness legacy restores the earlier gate.

Example input:
```json
{"action":"record","text":"Review the draft","souls":[{"soul":"mentor","role":"owner"}],"dueAt":"2026-11-12","tags":["promise"],"weight":0.8}
```

CLI: ghostpaw-souls trace record "Review the draft" --soul mentor:owner --tag promise --due +3d --json
Use trace roll 1 --next-due +7d to settle and carry a commitment forward atomically. Use trace list --state open --exclude-tag belief for commitments. Category prefixes use --tag-prefix series:. Read pages with --limit and --offset, or --all. Record JSONL atomically with trace record --batch file.jsonl (or --batch -). Use --import for historical update times. Compact old revision text only with an explicit trace compact command.

CLI: ghostpaw-souls trace settle 1 --as done --reason "Reviewed and delivered" --json
|js};
  }

let run_maintenance_pass =
  {
    name = "run-maintenance-pass";
    description =
      "Run the standard maintenance cycle, interpret results, and triage souls ready for refinement.";
    content =
      {js|# Run Maintenance Pass

Run this at the start of each work session, after depositing a batch of shards, or on a scheduled interval. The maintenance cycle is deterministic and cost-free.

## Procedure

1. **Run `review_souls` with view=maintenance.** This atomically fades exhausted shards and returns souls whose crystallization conditions are met. Running maintenance before any refinement decision ensures the evidence pool is clean and the readiness list is current.

2. **Check fadedShardCount.** If > 0, note how many shards have been cycled out. This is normal — evidence that has been fully cited gets retired from the active pool.

3. **Review the readySouls list.** Sort by priorityScore (already sorted). High score = many shards × high source diversity × age spread × recency. The top-ranked soul is the most overdue for refinement.

4. **For each ready soul, decide whether to proceed with refinement now or defer.** Proceed if: (1) there is time for a full refinement pass, (2) the soul is not already undergoing a level-up, and (3) the evidence has had sufficient time to crystallize. Defer otherwise.

5. **For souls you decide to act on:** use `inspect_souls_item` to get the profile (capacity, trait count, health) and set includeEvidence=true to get the full evidence report with clusters and suggested actions.

## Notes

If readySouls is empty after maintenance, there is nothing to refine. Return to observation. The system is working correctly.|js};
  }

let produce_trait_proposals_from_evidence =
  {
    name = "produce-trait-proposals-from-evidence";
    description =
      "Read an evidence report, interpret signals, and propose add/revise/revert trait mutations.";
    content =
      {js|# Produce Trait Proposals from Evidence

Use this after running a maintenance pass and selecting a soul for refinement. Only proceed if crystallization is ready.

## Procedure

1. **Get the evidence report.** Use `inspect_souls_item` with includeEvidence=true for the soul. Read the full evidence report — clusters, trait signals, tensions, consolidation suggestions, promotion candidates, and suggested actions.

2. **Evaluate novel clusters.** For each novel cluster (alignment.kind = "novel"): is the pattern sufficiently distinct from existing traits? Does it represent a real behavioral pattern or a one-off incident? Novel clusters with weight > 1.5 and 2+ sources warrant a new trait proposal.

3. **Evaluate stale traits.** For each stale trait signal (stale = true): does the principle still reflect current behavior? Can you cite 2+ shards supporting it? If not, it is a revert or revision candidate.

4. **Evaluate consolidation suggestions.** For each suggestion: are the paired principles genuinely saying the same thing in different words, or are they usefully distinct? If genuinely redundant, propose a revision to the higher-citation trait to absorb the other.

For atomic application, use `refine_soul` action `refine_with_evidence` (`refinement apply` in the CLI), passing shardIds and optionally expectedRevision. Readiness and evidence checks warn by default; strict enforces them. Named operator corrections bypass the gate and are audited. Inspect with history=true to review wording changes.

5. **Produce a ranked list of proposed mutations:** (1) new traits from novel clusters, (2) revisions for stale or poorly evidenced traits, (3) reverts for traits with negative-signal evidence. Limit to the highest-value changes — do not saturate the soul with too many mutations at once.

6. **Apply each approved proposal** using `refine_soul` with the appropriate action (add_trait, revise_trait, revert_trait). Always include a specific provenance that references the evidence that drove the mutation.

7. **Stamp attunement** using `refine_soul` with action=stamp_attuned to record the attunement timestamp.

## Notes

Do not act on a single shard. Do not act on a single source. Evidence must converge across 2+ sources and 2+ clusters before a mutation is warranted. The suggestedActions list in the report is a starting triage, not a binding instruction.|js};
  }

let judge_consolidation_versus_promotion =
  {
    name = "judge-consolidation-versus-promotion";
    description =
      "Decide whether to consolidate, promote, or carry each trait during a level-up plan.";
    content =
      {js|# Judge Consolidation versus Promotion

Use this while constructing a level-up plan, after validating that crystallization is ready and the soul is at or near trait capacity.

## Procedure

1. **Read the evidence report and soul profile.** Use `inspect_souls_item` with includeEvidence=true. Collect: active trait list, trait signals (tenure, citationDensity, essenceRedundancy, stale, survivalCount), promotion candidates ranked by score, and consolidation suggestions.

2. **For each active trait, assign a disposition: PROMOTE, CONSOLIDATE, or CARRY.**

   - **PROMOTE** if: essenceRedundancy > 0.3 AND tenure > 0.7 AND citationDensity > 0.05. The principle is old, well-evidenced, and already echoed in the essence. Absorbing it into the essence does not lose information.
   - **CONSOLIDATE** if: similarity score with another trait is > 0.4 AND the paired traits cover the same behavioral domain. Merge into a single more comprehensive principle.
   - **CARRY** if: the trait is distinct, actively evidenced (citationDensity > 0.02), and not redundant with any other carried or consolidated trait.

3. **Every active trait must appear exactly once in the plan:** either in consolidations.sourceTraitIds, promotedTraitIds, or carriedTraitIds. No trait may be omitted. Duplicates are a validation failure.

4. **Draft the new essence.** It should: (1) absorb the behavioral patterns from promoted traits without verbatim copying, (2) remain a coherent narrative identity statement (not a list), (3) be distinct from the current essence — if it is the same, no level-up is warranted, (4) target 3–5 sentences.

5. **Review the full plan before passing it to `level_up_soul` validate action.** Check: is the new essence genuinely different? Are all trait IDs accounted for exactly once? Are promoted traits actually redundant with the new essence? If any check fails, revise the plan.

## Notes

The default trait limit is 10. The default crystallization threshold is 3 pending shards. Do not level up if the soul has < 3 active traits — there is not enough structure to consolidate. Do not promote traits that would leave the soul without sufficient operating principles.|js};
  }

let execute_level_up_plan =
  {
    name = "execute-level-up-plan";
    description =
      "Validate, execute, and verify a level-up plan for a soul.";
    content =
      {js|# Execute Level-Up Plan

Use this after constructing a level-up plan via judge-consolidation-versus-promotion and confirming that crystallization is ready.

## Procedure

1. **Validate the plan.** Use `level_up_soul` with action=validate, the soulId, and the plan. Check the returned result: if valid=false, inspect the error (missingTraitIds, duplicateTraitIds, invalidTraitIds) and revise the plan.

2. **Do not proceed if validation fails.** Fix the plan and re-validate. Common issues: (1) a trait appears in multiple lists, (2) an inactive or merged trait ID is referenced, (3) an active trait was not included in any list.

3. **Execute the plan.** Once validated: use `level_up_soul` with action=execute, the same soulId and plan. Confirm the result returns the incremented level.

4. **Verify the post-level-up state.** Use `inspect_souls_item` to confirm: active trait count should be reduced (consolidated + promoted traits no longer active), soul level should be incremented, essence should match newEssence from the plan.

5. **Stamp attunement.** Use `refine_soul` with action=stamp_attuned. This marks the post-level-up baseline for the recency gate in future crystallization checks.

## Notes

If the level-up produces an unexpected result (wrong trait count, wrong essence, regression in behavior), use `level_up_soul` with action=revert immediately. The revert operation restores all consolidated traits and the previous essence.|js};
  }

let bootstrap_new_soul =
  {
    name = "bootstrap-new-soul";
    description =
      "Create a new soul with an initial essence and begin the observation cycle.";
    content =
      {js|# Bootstrap New Soul

Use this when introducing a new AI persona or role into the souls system for the first time.

## Procedure

1. **Draft the initial essence.** An essence is a narrative identity statement — not a list of traits. It should describe the core purpose, the primary operating mode, and the most important behavioral orientation of the soul. 3–5 sentences. First-person perspective is wrong; third-person is correct.

2. **Draft 2–4 initial traits.** Each trait needs a principle (the behavioral rule) and a provenance (the evidence or rationale that justifies it). Do not add traits you cannot yet justify — a soul with 0 traits and a strong essence is better than one with 5 unearned traits.

3. **Create the soul** using `manage_soul` with action=create. Provide name, essence (the drafted narrative), and description (a one-line summary of the soul's role).

4. **Add initial traits** using `refine_soul` with action=add_trait for each drafted trait. Include specific provenance for each.

5. **Deposit 2–3 initial observation shards** using `observe_soul` with action=drop. These should reflect the founding behavioral context — what the soul was observed doing when it was first instantiated.

6. **Verify the initial state.** Use `inspect_souls_item` to confirm: essence matches, traits are active, no unexpected capacity issues.

## Notes

Do not add more than 4 traits on bootstrap. The initial trait set is a hypothesis, not a final identity. Evidence will confirm, revise, or invalidate each trait in subsequent sessions.|js};
  }

let detect_and_fix_regression =
  {
    name = "detect-and-fix-regression";
    description =
      "Spot regression signals in evidence, use revert-trait or revert-level-up to restore identity integrity.";
    content =
      {js|# Detect and Fix Regression

Use this when behavioral quality signals drop after a refinement or level-up, or when evidence accumulates indicating a trait is producing harmful behavioral patterns.

## Procedure

1. **Get the evidence report.** Use `inspect_souls_item` with includeEvidence=true. Look for: novel clusters that contradict recently added traits, high-citation shards describing failures correlated with the last refinement, detected tensions between new and old traits.

2. **Identify the regression signal.** A regression is when a previously stable behavioral pattern deteriorates after a trait mutation or level-up. Distinguish between: (a) genuine regression caused by the last mutation, (b) newly observed pre-existing failure that was previously unobserved, (c) evidence from a biased source that does not represent overall behavior.

3. **Decide the intervention.** If the regression is caused by the last level-up: revert the level-up using `level_up_soul` with action=revert. This restores the previous essence and reactivates consolidated traits. If the regression is caused by a specific trait: revert that trait using `refine_soul` with action=revert_trait.

4. **Apply the chosen revert.** For trait revert: use `refine_soul` with action=revert_trait and the traitId. For level-up revert: use `level_up_soul` with action=revert and the soulId.

5. **Verify the post-revert state.** Use `inspect_souls_item` to confirm: trait status, soul level, and essence should match the pre-mutation baseline.

6. **After stabilizing:** deposit 1–2 observation shards using `observe_soul` describing the regression pattern, tagged appropriately. This evidence will inform the next refinement cycle to avoid repeating the same mutation.

## Notes

Revert is not failure — it is the error-correction mechanism. An identity that can be reverted and repaired is more resilient than one that accumulates drift. The goal is not to never make wrong mutations; it is to detect and correct them quickly.|js};
  }

let review_soul_health =
  {
    name = "review-soul-health";
    description =
      "Interpret the health metric, staleness signals, and capacity state to assess the overall condition of a soul.";
    content =
      {js|# Review Soul Health

Use this on a periodic basis (weekly, or whenever behavioral quality signals are ambiguous) to get an overall picture of each soul's health before deciding whether intervention is needed.

Record persistent dated facts and commitments with trace_soul; use traceIds when a behavioral shard interprets those facts. Review open and due traces with review_traces. Convergence requires three shards spanning two sources; readiness legacy restores the earlier gate.

## Procedure

1. **List all active souls.** Use `review_souls` with view=list. Note each soul's level and any capacity warnings.

2. **Inspect each soul.** Use `inspect_souls_item` for each to get: health score (0–1), activeTraitCount/traitLimit ratio, pendingShardCount, and crystallizationReady flag.

3. **Interpret the health score:**
   - **≥ 0.7:** Healthy. Traits are fresh, evidence is flowing, capacity headroom exists. Continue normal observation cycle.
   - **0.4–0.69:** Warning zone. One or more signals are degraded. Use `inspect_souls_item` with includeEvidence=true to identify which dimension is causing the drop.
   - **< 0.4:** Needs attention. The soul is stale, at capacity, or evidence-starved. A refinement pass is overdue or the soul needs new observations.

4. **For souls scoring < 0.7:** use `inspect_souls_item` with includeEvidence=true to get the full evidence breakdown. Focus on the suggestedActions list and the stale trait signals.

5. **For each warning/unhealthy soul, determine the intervention:**
   - If pendingShardCount is low — increase observation frequency.
   - If stale trait count is high — run produce-trait-proposals-from-evidence.
   - If atCapacity — run judge-consolidation-versus-promotion and execute-level-up-plan.
   - If crystallizationReady — run the full refinement cycle.

6. **After completing any needed intervention:** stamp attunement using `refine_soul` with action=stamp_attuned to reset the recency baseline.

## Notes

Health is a lagging indicator — it reflects the accumulated state of evidence, trait freshness, and capacity. A sudden drop usually means a trait has gone stale or the observation rate has dropped. A sustained low score means the soul is being neglected.|js};
  }

let all =
  [
    observe_behavior_well;
    record_and_settle_traces;
    run_maintenance_pass;
    produce_trait_proposals_from_evidence;
    judge_consolidation_versus_promotion;
    execute_level_up_plan;
    bootstrap_new_soul;
    detect_and_fix_regression;
    review_soul_health;
  ]

let find name = List.find_opt (fun guide -> guide.name = name) all
