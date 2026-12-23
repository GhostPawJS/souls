(** The [soul] namespace of the npm package. *)

let soulsSoulEssence = Mentor.essence

let soulsSoulTraits =
  Json.list
    (fun (trait : Mentor.trait) ->
      Json.record
        [ ("principle", Json.text trait.principle); ("provenance", Json.text trait.provenance) ])
    Mentor.traits

let soulsSoul =
  Json.record
    [
      ("slug", Json.text Mentor.mentor.slug);
      ("name", Json.text Mentor.mentor.name);
      ("description", Json.text Mentor.mentor.description);
      ("essence", Json.text soulsSoulEssence);
      ("traits", soulsSoulTraits);
    ]

let renderSoulsSoulPromptFoundation soul options =
  let soul = Given.default soulsSoul soul in
  let text record name = Json.display (Json.get record name) in
  Mentor.render
    ~include_provenance:(Json.get options "includeProvenance" <> Json.boolean false)
    {
      slug = text soul "slug";
      name = text soul "name";
      description = text soul "description";
      essence = text soul "essence";
      traits =
        List.map
          (fun trait ->
            { Mentor.principle = text trait "principle"; provenance = text trait "provenance" })
          (Json.items (Json.get soul "traits"));
    }
