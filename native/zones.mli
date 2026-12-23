(** The world's time zones, from a table inside the program: no zone files are needed, and the
    answers are those of [Intl] in the Node.js release that {!Zones_data} was generated with.

    Nothing is prepared at start-up; a zone is unpacked when it is first asked for. The functions may
    be used by several domains at once. *)

type t

(** The zone of an IANA name or alias in any case ([europe/berlin], [US/Pacific], [EST5EDT]), or of a
    fixed offset with two-digit hours up to 23 ([+05], [-0530], [+05:30]). Nothing for what [Intl]
    refuses, such as [GMT+5], [Factory] or a name with blanks around it. *)
val find : string -> t option

(** Milliseconds that clocks in the zone are ahead of UTC at an instant, given in milliseconds since
    1970. Before standard time this is local mean time to the second; the present rules hold for all
    the future. Changes before 1800 are not known. *)
val offset : t -> float -> float

(** The short British name of the time in use: [CET], [BST], [UTC], [GMT-5], [GMT+5:30]. *)
val label : t -> float -> string
