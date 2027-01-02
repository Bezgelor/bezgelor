defmodule BezgelorWorld.Sweep.Audit do
  @moduledoc """
  Part A of the coverage sweep: a static audit of every quest, path mission and quest item in scope
  (`BezgelorWorld.Sweep.Scope`) against the server's code paths. No server, no database. Every
  quest objective, mission and item gets a status and, where it cannot work, concrete reasons.

  Statuses: `"ok"`, `"at_risk"` (the mechanism exists but something it depends on is missing or
  unknown: a spell effect type no handler runs, an unproven stand-in) and `"blocked"` (a player cannot
  complete it through this server as it stands). Reasons are `%{code, severity, detail, ...}`; the codes:

    * `no_rule` - no `ObjectiveRules` / handler route for this objective type and data shape
      (`BezgelorWorld.Sweep.Semantics.route/2`, the semantic registry's generalisation routing)
    * `target_no_spawn` - the creatures (or TargetGroup members) it needs have no spawn
      (creature_spawns.json + designed_spawns.json + the object spawns the zone makes + the tutorial's)
    * `activate_spell_unhandled_effect` - every spawned target's activate spell (with the spells it
      leads to) has effect types no handler runs (`Spell.EffectCoverage`)
    * `activate_prereq_unhandled` - the activation prerequisite uses a type `Spell.Prerequisite` cannot evaluate
    * `quest_ability_unhandled_effect` - the SpellSuccess objective's spell has unhandled effect types
    * `giver_no_spawn` / `receiver_no_spawn` / `no_giver` - nobody to take the quest from or turn it in to
      (a quest a call delivers, or a task quest, is taken without a giver: `giver_reasons/1`)
    * `accept_prereq_unhandled` - the quest's own prerequisite uses an unhandled type
    * `pushed_item_missing` - a pushed item is not an Item2 row
    * `item_spell_unhandled_effect` / `item_prereq_unhandled` - a quest item's ItemSpecial spell or prerequisite
    * `path_*` - path mission codes, see `audit_mission/2`

  Unhandled spell effect types are `at_risk` unless the objective is credited by the spell cast alone
  (activation credit) - the credit does not wait for the effects - so a missing effect means the visible
  result (a signal, an animation, a state change) is missing, not the progress; the exact effect types are
  named so a person can decide.
  """

  alias BezgelorData.Paths, as: PathData
  alias BezgelorData.Store
  alias BezgelorWorld.DayOne.Knowledge
  alias BezgelorWorld.Path.Missions
  alias BezgelorWorld.Faction
  alias BezgelorWorld.Quest.{Communicator, DesignedCalls, Info, ObjectiveRules, Relations}
  alias BezgelorWorld.Spell.{EffectCoverage, Prerequisite}
  alias BezgelorWorld.Sweep.{Scope, Semantics}

  @schema "bezgelor.coverage_audit.v1"

  # Effect types every activate spell carries (Activate 0x07 is on the generic instant activation 1817 and
  # on nearly all object spells) and that the day-one runs complete quests without: not reported as a gap.
  # The registry calls its meaning unknown (status "unknown"); the unit activation credit does not wait for it.
  @benign_effects [0x07]

  # Collect objectives: CollectItem (4) and VirtualCollect (32). Each needs a source (`collect_sources/2`).
  @collect_types [4, 32]

  # Collect objectives of the scope with no source, left so on purpose: objective id => why. Each is checked
  # by `BezgelorWorld.Sweep.CollectSourcesTest` (an objective that gains a source must leave this list).
  @collect_gaps %{
    4652 => "quest 3626 has no title or objective text and needs quest 3647 first, which nothing gives (no giver, " <>
              "no call, no starter item, and its title text is missing too): cut content no player can take. " <>
              "Its three Equipment Crates (11898-11900, \"Q3626 - Quest Object\") have no spawn anywhere",
    4653 => "quest 3626 (see 4652)",
    4654 => "quest 3626 (see 4652)"
  }

  @doc "Collect objectives of the scope that have no source on purpose: `%{objective_id => why}`."
  def collect_gaps, do: @collect_gaps

  def schema, do: @schema

  @doc "Run the audit over `Scope.selected_quests/0` and the zones' path missions."
  def run do
    Relations.warm()
    ctx = %{sem: Semantics.context(), types: type_names(), effects: effect_names()}

    quests = Enum.map(Scope.selected_quests(), &audit_quest(&1, ctx))
    items = audit_items(quests, ctx)
    missions = audit_missions(ctx)

    # Quest status absorbs its items' status (an item the quest needs).
    %{
      schema: @schema,
      scope: scope_description(),
      quests: quests,
      items: items,
      path_missions: missions
    }
  end

  defp scope_description do
    %{
      max_level: Scope.max_level(),
      zones:
        for z <- Scope.selected_zones() do
          %{key: z.key, name: z.name, roots: z.roots, factions: z.factions, hubs: length(Scope.hubs(z))}
        end
    }
  end

  # -- names ---------------------------------------------------------------------------

  defp registry(name) do
    Path.join(Application.app_dir(:bezgelor_data, "priv/semantics"), name) |> File.read!() |> Jason.decode!()
  end

  defp type_names, do: for({k, v} <- registry("quest_objectives.json")["values"], into: %{}, do: {String.to_integer(k), v["name"]})
  defp effect_names, do: for({k, v} <- registry("spell_effects.json")["values"], into: %{}, do: {String.to_integer(k), v["name"]})

  defp effect_label(ctx, type), do: "#{Map.get(ctx.effects, type, "Effect")} 0x#{Integer.to_string(type, 16)}"

  # -- quests --------------------------------------------------------------------------

  defp audit_quest(q, ctx) do
    info = q.info
    comm? = Info.communicator_received?(info)

    givers = Relations.givers(q.id)
    receivers = Relations.receivers(q.id)

    quest_reasons =
      List.flatten([
        giver_reasons(info),
        no_giver_reason(givers, comm?, info),
        receiver_reasons(receivers, comm?),
        accept_prereq(info),
        pushed_item_reasons(info)
      ])

    objectives = Enum.map(info.objectives, &audit_objective(&1, q, ctx))

    required = Enum.reject(objectives, & &1.optional)
    reasons = quest_reasons ++ Enum.flat_map(objectives, & &1.reasons)

    %{
      id: q.id,
      title: q.title,
      level: q.level,
      zone: q.zone,
      factions: q.factions,
      status: status(quest_reasons ++ Enum.flat_map(required, & &1.reasons)),
      reasons: reasons,
      givers: givers,
      receivers: receivers,
      pushed_items: Info.pushed_items(info),
      objectives: objectives
    }
  end

  defp status(reasons) do
    cond do
      Enum.any?(reasons, &(&1.severity == "blocked")) -> "blocked"
      reasons != [] -> "at_risk"
      true -> "ok"
    end
  end

  @doc """
  The `giver_no_spawn` reason of a quest (an id or its `Info`): `[]` when a player can take it, else the
  givers none of whom stands in the world.

  A player takes a quest without a giver in the server's other ways (`QuestLog`, `check_giver/2`): from a
  call that delivers it and rings (a client-started CommunicatorMessages row, which the client rings itself;
  a server-started row with a WorldZone to ring it in, `Communicator.call_zone/1`; a designed call), and a
  task quest (Quest2 type 11) with no starter item, which the client's zone UI offers. "Strange Flowers"
  (5106) has only Avra Darkos 21861 for a giver, who stands nowhere, and call 4456 delivers it.
  """
  def giver_reasons(quest_id) when is_integer(quest_id) do
    {:ok, info} = Info.get(quest_id)
    giver_reasons(info)
  end

  def giver_reasons(info) do
    givers = Relations.givers(info.id)

    if givers == [] or Info.communicator_received?(info) or Scope.spawned_any?(givers) or
         taken_without_giver?(info),
       do: [],
       else: [reason("giver_no_spawn", "blocked", "givers #{names(givers)} have no spawn", givers: givers)]
  end

  defp taken_without_giver?(info) do
    Enum.any?(Communicator.delivering(info.id), &rings?/1) or DesignedCalls.quest?(info.id) or
      (Info.field(info, :type) == 11 and Info.starter_items(info) == [])
  end

  defp rings?(row), do: Bitwise.band(Map.get(row, :flags, 0), 1) == 0 or Communicator.call_zone(row) != nil

  # A quest nobody gives. Quest2.preq_item names an item whose use starts it (Item2 quest2IdActivation): the
  # player accepts it from the bag (ClientQuestAccept with the item's location, Zone.PlayerQuests.accept/5).
  # An item that does not name this quest does not start it.
  defp no_giver_reason([], false, info) do
    case Info.field(info, :preq_item) do
      0 ->
        [reason("no_giver", "blocked", "no creature gives this quest (no questIdGiven), it is not communicator-received and no item starts it")]

      item ->
        if Store.item_quest_activation(item) == info.id do
          []
        else
          [reason("item_start_unhandled", "blocked", "the quest's Quest2.preq_item #{item} (#{item_name(item)}) does not name it in Item2 quest2IdActivation; no creature gives it", item: item)]
        end
    end
  end

  defp no_giver_reason(_, _, _), do: []

  defp receiver_reasons([], _), do: []


  defp receiver_reasons(receivers, comm?) do
    if comm? or Scope.spawned_any?(receivers),
      do: [],
      else: [reason("receiver_no_spawn", "blocked", "receivers #{names(receivers)} have no spawn", receivers: receivers)]
  end

  defp accept_prereq(info) do
    case Info.field(info, :prerequisiteId) do
      0 -> []
      id -> prereq_reasons(id, "accept_prereq_unhandled", "quest accept prerequisite") ++ retired(id)
    end
  end

  # A prerequisite made of level conditions only that no level 1-15 meets: the quest is retired
  # (4106 and 6232 are "level < 1": 52 retired quests, see the semantic registry report).
  defp retired(id) do
    with {:ok, _flags, conditions} <- Prerequisite.trace(id, Semantics.full_unit()),
         true <- conditions != [] and Enum.all?(conditions, fn {{type, _, _, _}, _} -> type == 1 end),
         false <- Enum.any?(1..15, &Prerequisite.met?(id, %{Semantics.full_unit() | level: &1})) do
      [reason("accept_prereq_unsatisfiable", "blocked", "quest accept prerequisite #{id} is made of level conditions that no level 1-15 character meets: the quest is retired", prerequisite: id)]
    else
      _ -> []
    end
  end

  defp pushed_item_reasons(info) do
    Enum.flat_map(Info.pushed_items(info), fn {item_id, _n} ->
      cond do
        not match?({:ok, _}, Store.get(:items, item_id)) ->
          [reason("pushed_item_missing", "blocked", "pushed item #{item_id} is not an Item2 row", item: item_id)]

        true ->
          []
      end
    end)
  end

  defp item_name(item_id) do
    with {:ok, i} <- Store.get(:items, item_id), t when is_binary(t) <- Knowledge.text(Map.get(i, :name_text_id)), do: t, else: (_ -> "?")
  end

  # Activations of an objective count each unit once per player: it needs as many units as its count.
  defp too_few_spawns(o, ids) do
    # (A unit can count for several: `ObjectiveRules.pieces/1`.)
    each = fn id -> if ObjectiveRules.counts_pieces?(o), do: ObjectiveRules.pieces(id), else: 1 end
    places = ids |> Enum.map(&(length(Scope.places(&1)) * each.(&1))) |> Enum.sum()

    if o.count > 1 and places < o.count,
      do: [reason("target_too_few_spawns", "at_risk", "objective #{o.id} needs #{o.count} activations of distinct units, but #{names(ids)} have only #{places} spawn(s)", places: places, labels: ["activate"])],
      else: []
  end

  # A prerequisite row's unhandled condition types (Spell.Prerequisite.trace).
  defp prereq_reasons(0, _, _), do: []

  defp prereq_reasons(id, code, what) do
    case Prerequisite.trace(id, Semantics.full_unit()) do
      {:ok, _flags, conditions} ->
        types = for {{type, _c, _o, _v}, :unhandled} <- conditions, uniq: true, do: type

        if types == [],
          do: [],
          else: [reason(code, "blocked", "#{what} #{id} uses prerequisite types #{Enum.join(types, ", ")} that the evaluator cannot evaluate", prerequisite: id, types: types)]

      :error ->
        [reason(code, "blocked", "#{what} #{id} is not a Prerequisite row", prerequisite: id)]
    end
  end

  # -- objectives ----------------------------------------------------------------------

  defp audit_objective(o, q, ctx) do
    optional = Info.optional?(o) or Info.hidden?(o)
    type_name = Map.get(ctx.types, o.type, "Unknown#{o.type}")
    route = Semantics.route(o, ctx.sem)
    plan = Knowledge.plan(o)
    sources = if o.type in @collect_types, do: collect_sources(o, q), else: nil

    reasons =
      cond do
        route == nil ->
          [reason("no_rule", "blocked", no_rule_detail(o, type_name, plan), type: o.type, labels: [type_name])]

        sources == [] ->
          [reason("collect_no_source", "blocked", collect_detail(o, type_name), item: o.data, labels: [type_name])]

        sources != nil and not Keyword.has_key?(sources, :target_group) ->
          []

        true ->
          target_reasons(o, plan, ctx)
      end

    %{
      id: o.id,
      type: o.type,
      type_name: type_name,
      text: Knowledge.objective_text(o.id),
      data: o.data,
      target_group: o.target_group,
      count: o.count,
      optional: optional,
      route: if(route, do: Atom.to_string(route)),
      plan: plan_label(plan),
      sources: source_labels(sources),
      reasons: reasons,
      status: if(optional and reasons != [], do: "optional", else: status(reasons))
    }
  end

  defp no_rule_detail(o, type_name, plan) do
    extra =
      case plan do
        {:unsupported, why} -> "; " <> why
        {kind, []} when kind in [:kill, :activate, :talk] -> "; it names no creature (no data, empty TargetGroup)"
        _ -> ""
      end

    "no ObjectiveRules / handler rule for #{type_name} (type #{o.type}), data #{o.data}, TargetGroup #{o.target_group}#{extra}"
  end

  defp plan_label({kind, _}) when is_atom(kind), do: Atom.to_string(kind)
  defp plan_label({kind, _, _}) when is_atom(kind), do: Atom.to_string(kind)
  defp plan_label(_), do: nil

  defp target_reasons(o, {kind, ids}, ctx) when kind in [:kill, :activate, :talk] and ids != [] do
    spawned = Enum.filter(ids, &Scope.spawned?/1)

    cond do
      spawned == [] ->
        [reason("target_no_spawn", "blocked", "#{kind} targets #{names(ids)} have no spawn", targets: Enum.take(ids, 8), labels: [Atom.to_string(kind)])]

      kind == :activate ->
        too_few_spawns(o, ids) ++ activation_reasons(o, spawned, ctx)

      true ->
        []
    end
  end

  # VirtualCollect whose group holds both objects to use and creatures to fight: both lists are
  # checked, as the activate and kill shapes are (the usable members need an activation, the rest a
  # kill).
  defp target_reasons(o, {:mixed, use, fight}, ctx) do
    target_reasons(o, {:activate, use}, ctx) ++ target_reasons(o, {:kill, fight}, ctx)
  end

  # The holdout brings its attackers (`Scope.places/1`).
  defp target_reasons(o, {:holdout, holdout}, ctx), do: target_reasons(o, {:kill, Knowledge.attackers(holdout)}, ctx)

  # The quest's item is used on the targets: they must spawn, and the item must exist.
  defp target_reasons(o, {:use_item, _item_id, ids}, _ctx) do
    spawned = Enum.filter(ids, &Scope.spawned?/1)

    cond do
      spawned == [] ->
        [reason("target_no_spawn", "blocked", "use targets #{names(ids)} have no spawn", targets: Enum.take(ids, 8), labels: ["use_item"])]

      true ->
        too_few_spawns(o, ids)
    end
  end

  defp target_reasons(o, {:spell, spell, _}, ctx) do
    case effect_gaps([spell]) do
      [] -> []
      types -> [reason("quest_ability_unhandled_effect", "at_risk", "quest ability spell #{spell} (objective #{o.id}) has effect types no handler runs: #{labels(ctx, types)}", spell: spell, types: types, labels: Enum.map(types, &effect_label(ctx, &1)))]
    end
  end

  defp target_reasons(_o, _plan, _ctx), do: []

  # The player activates one of the spawned targets: at least one must have a clean activation.
  defp activation_reasons(_o, spawned, ctx) do
    checks = Enum.map(spawned, &{&1, activation_issues(&1)})

    if Enum.any?(checks, fn {_c, %{prereq: p, effects: e}} -> p == [] and e == [] end) do
      []
    else
      prereq = checks |> Enum.flat_map(fn {_, i} -> i.prereq end) |> Enum.uniq()
      effects = checks |> Enum.flat_map(fn {_, i} -> i.effects end) |> Enum.uniq() |> Enum.sort()

      List.flatten([
        if(prereq != [],
          do: [reason("activate_prereq_unhandled", "blocked", "activation prerequisites of #{names(spawned)} use unhandled prerequisite types #{Enum.join(prereq, ", ")}", types: prereq)],
          else: []
        ),
        if(effects != [],
          do: [reason("activate_spell_unhandled_effect", "at_risk", "activate spells of #{names(spawned)} have effect types no handler runs: #{labels(ctx, effects)}", types: effects, labels: Enum.map(effects, &effect_label(ctx, &1)))],
          else: []
        )
      ])
    end
  end

  defp activation_issues(creature_id) do
    c = Knowledge.creature(creature_id) || %{}
    spells = for i <- 0..3, s = Map.get(c, :"spell4IdActivate0#{i}", 0), s not in [0, nil], do: s

    prereq_ids = for i <- 0..3, p = Map.get(c, :"prerequisiteIdActivateSpell0#{i}", 0), p not in [0, nil], do: p

    prereq =
      for p <- prereq_ids,
          {:ok, _, conds} <- [Prerequisite.trace(p, Semantics.full_unit())],
          {{type, _, _, _}, :unhandled} <- conds,
          uniq: true,
          do: type

    %{effects: effect_gaps(spells), prereq: prereq}
  end

  # Unhandled effect types in the spells' closure.
  defp effect_gaps([]), do: []

  defp effect_gaps(spells) do
    cov = EffectCoverage.coverage(EffectCoverage.closure(spells))

    for {type, outcomes} <- cov.by_type, Map.get(outcomes, :unhandled, 0) > 0, type not in @benign_effects, do: type
  end

  defp labels(ctx, types), do: Enum.map_join(Enum.sort(types), ", ", &effect_label(ctx, &1))

  defp names(ids) do
    shown = ids |> Enum.take(3) |> Enum.map_join(", ", fn id -> "#{id} (#{Knowledge.creature_name(id) || "?"})" end)
    if length(ids) > 3, do: shown <> " and #{length(ids) - 3} more", else: shown
  end

  defp reason(code, severity, detail, extra \\ []) do
    Map.merge(%{code: code, severity: severity, detail: detail}, Map.new(extra))
  end

  # -- collect objectives ----------------------------------------------------------------

  @doc """
  Where a player gets the item of a collect objective (CollectItem 4, VirtualCollect 32), as a keyword
  list of `{kind, ids}`; `[]` when nothing gives it. The kinds are the server's ways to hand it out:

    * `:target_group` - a spawned member of the objective's TargetGroup that the player can kill, use
      or pass through (`PlayerQuests.quest_drops/2` for CollectItem, the VirtualCollect kill and
      activation rules of `ObjectiveRules`);
    * `:designed_drop` - a spawned creature of the designed collect drops
      (`BezgelorData.Store.collect_drops/1`, docs/design/designed-values.md, "Collect item drops");
    * `:pushed` - the quest puts the item in the bags on accept (Quest2 `pushed_itemId*`);
    * `:vendor` - a spawned vendor sells it (for VirtualCollect: a vendor of the TargetGroup sells its
      twin, `ObjectiveRules.purchase_matches?/3`);
    * `:quest_reward` - another quest pays it out (Quest2Reward type 1).

  A spell effect that gives an item (GiveItemToPlayer 0x2B) is no source: the server does not run it.
  """
  def collect_sources(%{type: 4, data: item} = o, %{info: info} = q) do
    Enum.reject(
      [
        target_group: creditable_members(o.target_group, q.factions),
        designed_drop: Enum.filter(designed_droppers(o), &Scope.spawned?/1),
        pushed: if(Enum.any?(Info.pushed_items(info), &(elem(&1, 0) == item)), do: [info.id], else: []),
        vendor: Map.get(vendor_items(), item, []),
        quest_reward: Enum.reject(Map.get(reward_items(), item, []), &(&1 == info.id))
      ],
      fn {_kind, ids} -> ids == [] end
    )
  end

  def collect_sources(%{type: 32} = o, q) do
    buys =
      case Knowledge.plan(o) do
        {:buy, buys} -> buys |> Enum.map(&elem(&1, 0)) |> Enum.filter(&Scope.spawned?/1) |> Enum.uniq()
        _ -> []
      end

    # With no TargetGroup, the creatures its text names (`ObjectiveRules.virtual_collect_text_units/1`).
    named =
      o
      |> BezgelorWorld.Quest.ObjectiveRules.virtual_collect_text_units()
      |> Kernel.++(o |> BezgelorWorld.Quest.ObjectiveRules.virtual_collect_reference() |> Map.values() |> Enum.concat())
      |> Enum.filter(&(Scope.spawned?(&1) and creditable?(&1, q.factions)))

    Enum.reject([target_group: creditable_members(o.target_group, q.factions), named: named, vendor: buys], fn {_k, ids} -> ids == [] end)
  end

  # The TargetGroup's spawned members a player of the quest's factions can earn the item from: used (an
  # activate spell or prompt), passed through, or fought (`Faction.units_hostile?/2`, with the Creature2
  # row's faction: a spawn's own faction may differ).
  defp creditable_members(0, _factions), do: []

  defp creditable_members(tg, factions) do
    tg
    |> Knowledge.group_members()
    |> Enum.uniq()
    |> Enum.filter(&(Scope.spawned?(&1) and creditable?(&1, factions)))
  end

  defp creditable?(cid, factions) do
    Knowledge.usable?(cid) or ObjectiveRules.pass_through_unit?(cid) or
      Enum.any?(factions, &fightable?(cid, Scope.faction_id(&1)))
  end

  defp fightable?(cid, player_faction) do
    creature = %{type: :creature, creature_id: cid, faction: Map.get(Knowledge.creature(cid) || %{}, :factionId, 0)}
    Faction.units_hostile?(%{type: :player, faction: player_faction, reputation: %{}}, creature)
  end

  defp designed_droppers(%{quest_id: quest_id, id: objective_id}) do
    for %{objective_id: ^objective_id, creature_ids: ids} <- Store.collect_drops_of_quest(quest_id), id <- ids, do: id
  end

  defp designed_droppers(_o), do: []

  # Item2 id => spawned vendors that sell it (a captured vendor window or a vendor stock list).
  defp vendor_items do
    cached(:vendor_items, fn ->
      for cid <- Map.keys(Scope.spawn_places()),
          {:ok, %{items: items}} <- [vendor_stock(cid)],
          item <- items,
          reduce: %{} do
        acc -> Map.update(acc, item.item_id, [cid], &Enum.uniq([cid | &1]))
      end
    end)
  end

  defp vendor_stock(cid) do
    with :error <- Store.get_entity_vendor(cid), do: BezgelorWorld.Vendor.stock(cid)
  end

  # Item2 id => quests whose Quest2Reward of type Item (1) pays it out.
  defp reward_items do
    cached(:reward_items, fn ->
      for r <- Store.list(:quest_rewards),
          Map.get(r, :quest2RewardTypeId) == 1,
          item = Map.get(r, :objectId, 0),
          item != 0,
          reduce: %{} do
        acc -> Map.update(acc, item, [Map.get(r, :quest2Id)], &Enum.uniq([Map.get(r, :quest2Id) | &1]))
      end
    end)
  end

  defp cached(key, fun) do
    k = {__MODULE__, key}

    case :persistent_term.get(k, :none) do
      :none -> fun.() |> tap(&:persistent_term.put(k, &1))
      v -> v
    end
  end

  defp collect_detail(o, type_name) do
    members = Knowledge.group_members(o.target_group) |> Enum.uniq()

    group =
      cond do
        o.target_group == 0 -> "no TargetGroup"
        members == [] -> "TargetGroup #{o.target_group} is empty"
        not Scope.spawned_any?(members) -> "TargetGroup #{o.target_group} members #{names(members)} have no spawn"
        true -> "TargetGroup #{o.target_group} members #{names(members)} can be neither used, passed through nor fought by its players"
      end

    what = if o.type == 4, do: "item #{o.data} (#{item_name(o.data)})", else: "virtual item #{o.data}"

    "nothing gives #{type_name} #{what}: #{group}; no designed drop, no item pushed on accept, no vendor, no quest reward"
  end

  defp source_labels(nil), do: nil
  defp source_labels(sources), do: for({kind, ids} <- sources, into: %{}, do: {Atom.to_string(kind), ids})

  # -- items ---------------------------------------------------------------------------

  # Quest items: those a quest pushes on accept and those its CollectItem objectives want.
  defp audit_items(quests, ctx) do
    by_id = Map.new(Scope.quests(), &{&1.id, &1})
    spell_items = spell_items()

    uses =
      for qr <- quests, q = by_id[qr.id], reduce: %{} do
        acc ->
          pushed = for {id, _} <- qr_pushed(qr), do: {id, :pushed}

          collected =
            for o <- q.info.objectives, id <- Info.collect_items(o), id != 0, do: {id, :collect}

          # Items whose use casts the spell of a SpellSuccess objective (the quest item for the objective).
          cast =
            for o <- q.info.objectives, o.type in [11, 13, 35, 36], id <- Map.get(spell_items, o.data, []), do: {id, :objective_spell}

          Enum.reduce(pushed ++ collected ++ cast, acc, fn {id, how}, a -> Map.update(a, id, [{qr.id, how}], &[{qr.id, how} | &1]) end)
      end

    uses
    |> Enum.map(fn {item_id, quests} -> audit_item(item_id, Enum.reverse(quests), ctx) end)
    |> Enum.sort_by(& &1.item_id)
  end

  defp qr_pushed(qr), do: qr.pushed_items

  # Spell4 id => Item2 ids whose ItemSpecial casts it on use.
  defp spell_items do
    specials = Map.new(Store.list(:item_specials), &{Map.get(&1, :id) || Map.get(&1, :ID), Map.get(&1, :spell4IdOnActivate, 0)})

    for link <- Store.list(:item_special_links),
        spell = Map.get(specials, Map.get(link, :itemSpecialId00), 0),
        spell != 0,
        reduce: %{} do
      acc -> Map.update(acc, spell, [Map.get(link, :id) || Map.get(link, :ID)], &[Map.get(link, :id) || Map.get(link, :ID) | &1])
    end
  end

  defp audit_item(item_id, quests, ctx) do
    case Store.get(:items, item_id) do
      {:ok, item} ->
        special = Store.get_item_special(item_id)
        spell = special && Map.get(special, :spell4IdOnActivate, 0)
        prereq = (special && Map.get(special, :prerequisiteIdGeneric00, 0)) || 0

        reasons =
          if spell in [nil, 0] do
            []
          else
            effects = effect_gaps([spell])

            List.flatten([
              if(effects != [],
                do: [reason("item_spell_unhandled_effect", "at_risk", "ItemSpecial spell #{spell} has effect types no handler runs: #{labels(ctx, effects)}", spell: spell, types: effects, labels: Enum.map(effects, &effect_label(ctx, &1)))],
                else: []
              ),
              prereq_reasons(prereq, "item_prereq_unhandled", "ItemSpecial prerequisite")
            ])
          end

        %{
          item_id: item_id,
          name: Knowledge.text(Map.get(item, :name_text_id)),
          usable: spell not in [nil, 0],
          spell4_id: spell,
          prerequisite: prereq,
          quests: Enum.map(quests, fn {q, how} -> %{quest: q, how: Atom.to_string(how)} end),
          status: status(reasons),
          reasons: reasons
        }

      :error ->
        r = reason("pushed_item_missing", "blocked", "item #{item_id} is not an Item2 row")

        %{item_id: item_id, name: nil, usable: false, spell4_id: nil, prerequisite: 0, status: "blocked", reasons: [r],
          quests: Enum.map(quests, fn {q, how} -> %{quest: q, how: Atom.to_string(how)} end)}
    end
  end

  # -- path missions ----------------------------------------------------------------------

  defp audit_missions(ctx) do
    for zone <- Scope.selected_zones(),
        faction <- zone.factions,
        ep <- episodes(zone),
        m <- PathData.episode_missions(ep.id, Scope.faction_id(faction)) do
      audit_mission(m, zone, faction, ep, ctx)
    end
    |> Enum.uniq_by(&{&1.id, &1.zone})
  end

  defp episodes(zone) do
    ids = Scope.zone_ids(zone)
    Enum.filter(Store.list(:path_episodes), &MapSet.member?(ids, &1.worldZoneId))
  end

  @path_names %{0 => "Soldier", 1 => "Settler", 2 => "Scientist", 3 => "Explorer"}

  @type_names %{
    0 => "Holdout", 2 => "Scan", 3 => "Explorer area", 4 => "Soldier assassinate", 5 => "Soldier demolition",
    6 => "Soldier rescue", 7 => "Soldier SWAT", 12 => "Explorer door", 13 => "Scavenger hunt", 14 => "Scan checklist",
    15 => "Vista", 16 => "Cartography", 17 => "Activate checklist", 18 => "Power map", 19 => "Settler hub",
    20 => "Field study", 21 => "Infrastructure", 22 => "Experimentation", 23 => "Specimen survey", 24 => "Datacube",
    25 => "Mayor", 26 => "Sheriff", 27 => "Scout"
  }

  @doc "Audit one PathMission row. Reasons use the codes `path_no_rule`, `path_no_spawn`, `path_no_plan`, `path_prereq_unhandled`."
  def audit_mission(m, zone, faction, ep, ctx) do
    type = m.pathMissionTypeEnum

    reasons =
      List.flatten([
        mission_type_reasons(m, type, ctx),
        prereq_reasons(Map.get(m, :prerequisiteId, 0), "path_prereq_unhandled", "mission prerequisite")
      ])

    %{
      id: m.id,
      name: Knowledge.text(m.localizedTextIdName),
      zone: zone.key,
      faction: Atom.to_string(faction),
      path: Map.get(@path_names, m.pathTypeEnum, "Path#{m.pathTypeEnum}"),
      episode: ep.id,
      type: type,
      type_name: Map.get(@type_names, type, "Type #{type}"),
      driven_by: driven_by(type),
      reasons: reasons,
      status: status(reasons)
    }
  end

  defp driven_by(type) do
    cond do
      type in [4, 5, 6, 7, 17] -> "Zone.PlayerPaths (kill / activation credit)"
      type == 0 -> "Scripts.PathHoldout (beacon)"
      type in [2, 14, 20, 23] -> "Path.Scientist (scanbot)"
      type in [24, 22] -> "Path.Scientist (activation)"
      type in [3, 15, 16, 12, 13, 18, 27] -> "Path.Explorer"
      true -> "Path.Settler"
    end
  end

  defp mission_type_reasons(m, type, _ctx) when type in [4, 5, 6, 7, 17] do
    case Missions.driver(m) do
      :none ->
        [reason("path_no_plan", "blocked", "no target row (objectId #{m.objectId}) for #{@type_names[type]} mission #{m.id}")]

      # (it counts the uses of its tool, which its beacon gives)
      {:use, _target} ->
        []

      {_kind, target} ->
        ids = Enum.uniq([Map.get(target, :creature2Id, 0) | PathData.target_group_creatures(Map.get(target, :targetGroupId, 0))]) |> Enum.reject(&(&1 == 0))
        soldier = PathData.soldier_mission(m.id)
        beacons = (soldier && soldier.beacons) || []

        List.flatten([
          cond do
            ids == [] -> [reason("path_no_plan", "blocked", "the target row names no creature")]
            not Scope.spawned_any?(ids) -> [reason("path_no_spawn", "blocked", "targets #{names(ids)} have no spawn", targets: Enum.take(ids, 8))]
            true -> []
          end,
          if(beacons != [] and not Scope.spawned_any?(beacons),
            do: [reason("path_no_spawn", "blocked", "beacons #{names(beacons)} have no spawn (the mission waits for its beacon)", targets: beacons)],
            else: []
          )
        ])
    end
  end

  defp mission_type_reasons(m, 0, _ctx) do
    case PathData.holdout(m.id) do
      nil ->
        [reason("path_no_plan", "blocked", "no holdout plan derived for mission #{m.id} (path_mission_targets.json)")]

      %{beacons: beacons} ->
        if beacons != [] and Scope.spawned_any?(beacons),
          do: [],
          else: [reason("path_no_spawn", "blocked", "holdout beacons #{names(beacons)} have no spawn", targets: beacons)]
    end
  end

  defp mission_type_reasons(m, type, _ctx) when type in [2, 14, 20, 23] do
    targets = PathData.scan_targets(m.id)

    cond do
      targets == [] -> [reason("path_no_plan", "blocked", "no scan targets derived for mission #{m.id}")]
      not Scope.spawned_any?(targets) -> [reason("path_no_spawn", "blocked", "scan targets #{names(targets)} have no spawn", targets: Enum.take(targets, 8))]
      true -> []
    end
  end

  defp mission_type_reasons(m, 24, _ctx) do
    if Enum.any?(PathData.datacube_creatures(), fn {cid, _} -> Scope.spawned?(cid) end),
      do: [],
      else: [reason("path_no_spawn", "blocked", "no datacube creature is spawned (mission #{m.id})")]
  end

  defp mission_type_reasons(m, 22, _ctx) do
    if Enum.any?(Map.keys(Scope.spawn_places()), &(PathData.experimentation_for_creature(&1) == m.objectId)),
      do: [],
      else: [reason("path_no_spawn", "blocked", "no creature of experimentation #{m.objectId} is spawned")]
  end

  defp mission_type_reasons(m, type, _ctx) when type in [3, 15, 27] do
    if BezgelorWorld.Path.Explorer.nodes(m) == [],
      do: [reason("path_no_plan", "blocked", "explorer area #{m.objectId} has no node with a place")],
      else: []
  end

  defp mission_type_reasons(_m, _type, _ctx), do: []
end
