(** All tools, in the order in which they are listed. *)

let all : Tool.t list =
  [
    Shard_tools.search;
    Soul_tools.review;
    Soul_tools.inspect;
    Shard_tools.observe;
    Soul_tools.refine;
    Soul_tools.level_up;
    Soul_tools.manage;
    Trace_tools.write;
    Trace_tools.review;
  ]

let find name = List.find_opt (fun (tool : Tool.t) -> tool.name = name) all

(** Which tool and action stand for which function of the library. *)
let mappings =
  let observe = Shard_tools.observe and refine = Soul_tools.refine in
  let level_up = Soul_tools.level_up and manage = Soul_tools.manage in
  let review = Soul_tools.review and inspect = Soul_tools.inspect in
  let search = Shard_tools.search in
  [
    ("dropShard", observe, Some "drop");
    ("dropShards", observe, Some "drop_batch");
    ("revealShards", observe, Some "reveal");
    ("searchShards", search, None);
    ("listShards", search, None);
    ("listSouls", review, Some "list");
    ("runMaintenance", review, Some "maintenance");
    ("crystallizationReadiness", review, Some "readiness");
    ("getSoulProfile", inspect, None);
    ("renderSoul", inspect, None);
    ("formatEvidence", inspect, Some "evidence");
    ("addTrait", refine, Some "add_trait");
    ("reviseTrait", refine, Some "revise_trait");
    ("revertTrait", refine, Some "revert_trait");
    ("reactivateTrait", refine, Some "reactivate_trait");
    ("citeShard", refine, Some "cite_shard");
    ("stampAttuned", refine, Some "stamp_attuned");
    ("levelUp", level_up, Some "execute");
    ("revertLevelUp", level_up, Some "revert");
    ("validateLevelUpPlan", level_up, Some "validate");
    ("createSoul", manage, Some "create");
    ("updateSoul", manage, Some "update");
    ("retireSoul", manage, Some "retire");
    ("awakenSoul", manage, Some "awaken");
  ]
