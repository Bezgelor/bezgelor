defmodule BezgelorWorld.DayOne.Knowledge do
  @moduledoc """
  What the day-one bot knows about the game, from the client's tables (the
  client has the same: quest givers and receivers from Creature2, objectives
  from QuestObjective, map markers from WorldLocation2, TargetGroup) and from
  the world's spawn list (where a player would read a guide or see the "!"
  on the map). Pure lookups, cached per world in `:persistent_term`.

  `plan/1` sorts an objective into what has to be done for it:

    * `{:kill, creature_ids}` - kill one of these (KillCreature, KillTargetGroup(s),
      named kills, VirtualCollect and CollectItem from monsters)
    * `{:activate, creature_ids}` - use one of these (ActivateEntity, SucceedCSI,
      ActivateTargetGroup(Checklist), Unknown10, VirtualCollect objects, GatheResource)
    * `{:use_item, item_id, creature_ids}` - use the quest's item on one of these, when the
      units have no activation of their own (a quest-gated item given on accept supplies it)
    * `{:talk, creature_ids}` - interact (TalkTo, TalkToTargetGroup)
    * `{:location, [{world, position}]}` - go there (EnterArea, marker objectives)
    * `{:zone, world_zone_id}` - enter a WorldZone (EnterZone)
    * `{:training_room, world_zone_id}` - enter a Combat Training Room through its teleporter
    * `{:follows_previous, event_id}` - a CompleteEvent that completes with the step before it (event 0: the
      designed `follow_up` stand-in, `ObjectiveRules.follow_up_stand_in?/1`)
    * `{:buy, [{vendor_creature_id, vendor_index, item_id}]}` - buy the objective's item from a vendor
      (VirtualCollect whose TargetGroup is a vendor: "Buy a bottle of Oxian Oil")
    * `{:spell, spell4_id, creature_ids}` - cast a spell (SpellSuccess)
    * `{:ride, vehicle_creature_id}` - board the quest vehicle and ride its route to the end
    * `{:escort, route}` - go to an escort's start (a watch: near its end) and keep beside the unit the
      server walks until it arrives (`BezgelorWorld.Escorts.route/1`)
    * `{:colour_game, game}` - use the game's panel and press the buttons of its bar in time
      (`BezgelorWorld.Scripts.DataMining`)
    * `{:holdout, holdout}` - start the step's holdout (`BezgelorData.QuestHoldouts`), then kill its waves at its
      place (`attackers/1`)
    * `{:quest, quest_id}` - complete another quest (CompleteQuest)
    * `{:event, data}` - a public event (CompleteEvent)
    * `{:unsupported, reason}` - nothing the bot (or the server) can drive
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.Info

  # QuestObjectiveType
  @kill_types [2, 46]
  @kill_group_types [8, 16]
  @activate_types [5, 9, 12]
  @activate_group_types [14, 23]

  @doc "Quest info (`BezgelorWorld.Quest.Info`), or nil."
  def info(quest_id) do
    case Info.get(quest_id) do
      {:ok, info} -> info
      :error -> nil
    end
  end

  # The minute of the countdown (public event 577's objective 4654), and time for the warpig and the three ancestors.
  @fights_of_passage %{
    quest_id: 5420,
    world: 22,
    position: {-5674.2, -978.8, -467.2},
    start: nil,
    waves: [%{spawns: [{23_138, 1}, {22_944, 1}, {22_945, 1}, {22_946, 1}]}],
    initial_spawn_time: 60_000,
    max_event_time: 150_000
  }

  @doc "The creatures a holdout sends (`plan/1`'s `{:holdout, holdout}`)."
  def attackers(holdout),
    do: for(%{spawns: spawns} <- holdout.waves, {creature, _} <- spawns, uniq: true, do: creature)

  defp colour_game(objective_id) do
    Enum.find(BezgelorWorld.Scripts.DataMining.games(), &(objective_id in [elem(&1.session, 0), elem(&1.hits, 0)]))
  end

  @doc "How long a holdout can take from its start, in ms, with time to be let in and to count."
  def holdout_budget(holdout), do: holdout.initial_spawn_time + holdout.max_event_time + 20_000

  @doc """
  How a holdout starts: the quest's objective that counts the unit it starts with, or that starts it once it is done,
  `{objective, index}`; that unit when no objective counts it, `{:unit, creature}` (Chronicler Holt, "Gallow's
  Departed"; the flag of "Striking Morale", whose step a script owns); or nil (it starts on the accept).
  """
  def holdout_start(%{start: {:step, objective_id}, quest_id: quest_id}),
    do: info(quest_id).objectives |> Enum.with_index() |> Enum.find(fn {o, _} -> o.id == objective_id end)

  def holdout_start(%{start: {how, creature}, quest_id: quest_id}) do
    step = if how == :talk, do: {:talk, [creature]}, else: {:activate, [creature]}

    info(quest_id).objectives
    |> Enum.with_index()
    |> Enum.find({:unit, creature}, fn {o, _} ->
      plan(o) == step and not BezgelorWorld.Script.Registry.owned_objective?(o.id)
    end)
  end

  def holdout_start(_holdout), do: nil

  @doc "A localized text, or nil."
  def text(0), do: nil
  def text(nil), do: nil

  def text(id) do
    case Store.get(:texts, id) do
      {:ok, text} when is_binary(text) -> text
      _ -> nil
    end
  end

  @doc "A quest's title."
  def title(quest_id) do
    case Store.get_quest(quest_id) do
      {:ok, q} -> text(Map.get(q, :localizedTextIdTitle))
      :error -> nil
    end
  end

  @doc "An objective's text (short, then full)."
  def objective_text(objective_id) do
    case Store.get_quest_objective(objective_id) do
      {:ok, o} ->
        text(Map.get(o, :localizedTextIdShort)) || text(Map.get(o, :localizedTextIdFull))

      :error ->
        nil
    end
  end

  @doc "A creature's name."
  def creature_name(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, c} -> text(Map.get(c, :localizedTextIdName))
      :error -> nil
    end
  end

  @doc "A creature's full Creature2 row, or nil."
  def creature(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, c} -> c
      :error -> nil
    end
  end

  @doc "A creature's difficulty (Creature2Difficulty id, 1 by default) — its summary row's `difficulty_id`."
  def creature_difficulty(creature_id) do
    case Store.get(:creatures, creature_id) do
      {:ok, c} -> Map.get(c, :difficulty_id, 1)
      :error -> 1
    end
  end

  # -- spawns -------------------------------------------------------------------

  @doc """
  The world's spawns (creatures, objects and resources) by creature id:
  `%{creature_id => [%{position, area_id}]}`.
  """
  def spawns(world_id) do
    cached({:spawns, world_id}, fn ->
      case Store.get_creature_spawns(world_id) do
        {:ok, data} ->
          creatures = for sp <- Map.get(data, :creature_spawns, []), do: Map.put(sp, :live, true)

          # Object spawns the zone spawns: CollectableUnit 8, MailBox 12,
          # BindPoint 19, HarvestUnit 5 and InstancePortal 14 (Zone.Creatures); the others (Simple
          # 10, doors, ...) aren't spawned.
          objects =
            for sp <- Map.get(data, :object_spawns, []),
                do:
                  Map.put(
                    sp,
                    :live,
                    Map.get(sp, :entity_type) in [8, 12, 19, 5, 14]
                  )

          # Include the datacubes the zone places from WorldLocation2 alongside the designed spawns.
          designed =
            (BezgelorWorld.DesignedSpawns.for_world(world_id) ++
               BezgelorWorld.Lore.DatacubeSpawns.spawn_defs(world_id))
            |> Enum.map(&Map.put(&1, :live, true))

          (creatures ++ objects ++ designed)
          |> Enum.filter(&is_integer(Map.get(&1, :creature_id)))
          |> Enum.group_by(& &1.creature_id, fn s ->
            spawn_record(s, %{
              position: List.to_tuple(Enum.map(s.position, &(&1 * 1.0))),
              area_id: Map.get(s, :area_id, 0) || 0,
              entity_type: Map.get(s, :entity_type, 0),
              live: s.live
            })
          end)
          |> Map.merge(tutorial_spawns(world_id), fn _cid, a, b -> a ++ b end)
          |> Map.merge(instance_spawns(world_id), fn _cid, a, b -> a ++ b end)

        # An instanced world: the spawns of its instance data (Combat Training Room).
        :error ->
          instance_spawns(world_id)
      end
    end)
  end

  # The spawns of a world's instance data (instances/*.json), also where captures exist: the
  # Exile arkship's file places the quest creatures its capture lacks.
  defp instance_spawns(world_id) do
    case BezgelorData.Instances.for_world(world_id) do
      nil ->
        %{}

      instance ->
        instance
        |> BezgelorData.Instances.spawns(:normal)
        |> Enum.group_by(& &1.creature_id, &spawn_record(&1, %{position: &1.position}))
    end
  end

  # The New Player Experience's own spawns (BezgelorWorld.Tutorial: the spec the server spawns
  # on arrival, for either faction; the captures lack the Dominion's guide and its simulation).
  defp tutorial_spawns(world_id) do
    case BezgelorWorld.Tutorial.spec(world_id) do
      %{spawns: spawns} ->
        spawns
        |> Enum.filter(&is_integer(&1.creature_id))
        |> Enum.group_by(& &1.creature_id, &spawn_record(&1, %{position: &1.position}))

      _ ->
        %{}
    end
  rescue
    _ -> %{}
  end

  # One spawn's record, the same keys from every source (`respawn_window/2` and
  # `unit_reuse_window/2` read them all): the instance and tutorial spawns had no
  # respawn_ms or difficulty_id, and five Exile runs crashed at level 6 on the missing key.
  defp spawn_record(s, fields) do
    Map.merge(
      %{
        difficulty_id: creature_difficulty(s.creature_id),
        respawn_ms: Map.get(s, :respawn_time_ms, 0) || 0,
        area_id: 0,
        entity_type: 0,
        live: true
      },
      fields
    )
  end

  @doc "Spawns of any of `creature_ids` in the world: [{creature_id, spawn}]."
  def spawns_of(world_id, creature_ids) do
    all = spawns(world_id)
    for cid <- creature_ids, spawn <- Map.get(all, cid, []), do: {cid, spawn}
  end

  @doc """
  The respawn window of `creature_ids` in `world_id`: the longest the server
  may keep one dead — for the importer's placeholder (`Respawn.placeholder_ms`)
  the top of the creature's difficulty range (`Respawn.range/1`; a
  difficulty-6 single elite comes back only after 180-360 s, so the bot waits
  out its 360 s top), else its own `respawn_time_ms` capped at 90 s. 0 when
  none of them respawns on a timer.
  """
  def respawn_window(world_id, creature_ids), do: window_of(spawns_of(world_id, creature_ids))

  @doc """
  The respawn window of spawn records `[{creature_id, spawn}]` (`respawn_window/2`), in
  the time scale's units: the server's respawn delays are scaled (`BezgelorCore.TimeScale`),
  so the window is too, and a scaled run does not wait the unscaled time.
  """
  def window_of(spawns) do
    spawns
    |> Enum.map(fn {_cid, sp} -> BezgelorCore.TimeScale.scale_ms(:respawn, raw_window(sp)) end)
    |> Enum.max(fn -> 0 end)
  end

  defp raw_window(sp) do
    placeholder = BezgelorWorld.Zone.Respawn.placeholder_ms()

    cond do
      sp.respawn_ms in [0, placeholder] and sp.difficulty_id != nil ->
        # The placeholder's rank range: wait out its top (Superior 150 s,
        # Prime 360 s); shorter ranges stay quick.
        sp.difficulty_id |> BezgelorWorld.Zone.Respawn.range() |> elem(1)

      true ->
        # A spawn's own timer: a caller waiting out a kill waits no longer than 90 s of it.
        min(sp.respawn_ms, 90_000)
    end
  end

  @doc """
  The cast time (ms) of the unit's activate spell: the spell the client casts on
  ClientActivateUnitCast. The Creature2's `activateSpellCastTime` when it is set (5,352
  units, mostly 2000 ms on the instant 1817), else the unit's activate spell's (the first
  of `spell4IdActivate00..03`; 2-8 s for quest objects), as the client and the server
  both take it (`Zone.ClientSideInteractions.activate_cast_time/3`). The client's own
  cast replaces an in-flight one of the same base spell, so a harness must wait this long
  before it acts again.
  """
  def activate_cast_time(creature_id) do
    case creature(creature_id) do
      %{activateSpellCastTime: ms} when is_integer(ms) and ms > 0 -> ms
      _ -> activate_spell_field(creature_id, :cast_time)
    end
  end

  @doc """
  The unit's activate spell (Spell4 id, the first of `spell4IdActivate00..03`), or nil.
  """
  def activate_spell(creature_id) do
    case creature(creature_id) do
      nil -> nil
      c -> first_activate_spell(c)
    end
  end

  @doc """
  The Spell4 cooldown (ms) of the unit's activate spell, from its last cast. The client
  offers the unit again only when it has run, and the server refuses a press inside it
  (CastResult 0x0F): the ICI Aegis Interfaces' 53454 ("Hack $m(creature=33126)",
  Invasive Intelligence 6987) has 2 s, longer than the bot took from one console to the
  next. `0` when the spell has none.
  """
  def activate_cooldown(creature_id), do: activate_spell_field(creature_id, :cooldown)

  defp activate_spell_field(creature_id, field) do
    with id when id not in [0, nil] <- activate_spell(creature_id),
         {:ok, sp} <- BezgelorData.Store.get(:spells, id) do
      Map.get(sp, field) || 0
    else
      _ -> 0
    end
  end

  @doc """
  How long a used unit stays spent for the player before it can be used again: the
  used-unit record lasts the spawn's respawn period from the use (`QuestLog`,
  `Zone.Instance.hide_spent_unit`), a designed 5 minutes when the spawn has no
  timer. `0` when the creature has no spawn here (nothing to wait for).
  """
  def unit_reuse_window(world_id, creature_id),
    do: reuse_window_of(spawns_of(world_id, [creature_id]))

  @doc "The reuse window of spawn records `[{creature_id, spawn}]` (`unit_reuse_window/2`); 0 for none."
  def reuse_window_of(spawns) do
    case Enum.map(spawns, &unit_record_ms/1) do
      [] -> 0
      windows -> Enum.max(windows)
    end
  end

  # The server keeps a used unit's record for its respawn period, scaled as the respawn is
  # (Zone.Creatures.life_ms/1 scales it the same way).
  defp unit_record_ms({_cid, sp}) do
    ms = if is_integer(sp.respawn_ms) and sp.respawn_ms > 0, do: sp.respawn_ms, else: 300_000
    BezgelorCore.TimeScale.scale_ms(:respawn, ms)
  end

  @doc """
  The units one of which has to be used first for the use of this one to count, as the client's own conditions say
  (`BezgelorWorld.Zone.ClientSideInteractions.tools/1`): the Medspray Dispenser for a wounded patient of 4760. Else [].
  """
  def tools_for(creature_id) do
    case creature(creature_id) do
      nil -> []
      c -> BezgelorWorld.Zone.ClientSideInteractions.tools(c)
    end
  end

  defp first_activate_spell(creature) do
    Enum.find_value(0..3, fn i ->
      id = Map.get(creature, :"spell4IdActivate0#{i}", 0)
      if id not in [0, nil], do: id
    end)
  end

  @doc """
  Quests offered by creatures spawned in this world:
  `%{quest_id => [{giver creature id, position}]}`.
  """
  def quests_offered(world_id) do
    cached({:offered, world_id}, fn ->
      for {cid, spawns} <- spawns(world_id),
          c = creature(cid),
          c != nil,
          quest_id <- quest_ids(c, "questIdGiven"),
          spawn <- spawns,
          reduce: %{} do
        acc -> Map.update(acc, quest_id, [{cid, spawn.position}], &[{cid, spawn.position} | &1])
      end
    end)
  end

  @doc """
  Is the creature one a character of `player_faction` (166 Dominion, 167 Exile) sees as an
  enemy (`BezgelorWorld.Faction.client_disposition/2`)? The client offers no conversation with
  an enemy, so no player takes a quest from one. "Support Training: Healing" (10073) is open to
  both factions (Quest2 questPlayerFactionEnum 2) but its giver stands in Deradune as a Dominion
  creature, and its TargetGroup (14055) holds the Dominion M.A.C. (70966): an Exile can't heal
  an enemy, and the bot, which only looked at the quest's own faction, took it and was stuck.
  """
  def hostile_to?(creature_id, player_faction) do
    case creature(creature_id) do
      %{factionId: faction} when is_integer(faction) and faction > 0 ->
        BezgelorWorld.Faction.client_disposition(player_faction, faction) == :hostile

      _ ->
        false
    end
  end

  @doc "Receivers of a quest spawned in this world: [{creature id, position}]."
  def receivers_in(world_id, quest_id) do
    receivers = BezgelorWorld.Quest.Relations.receivers(quest_id)
    for {cid, spawn} <- spawns_of(world_id, receivers), do: {cid, spawn.position}
  end

  defp quest_ids(creature, prefix) do
    for i <- 0..24,
        key = String.to_atom(prefix <> String.pad_leading(Integer.to_string(i), 2, "0")),
        q = Map.get(creature, key, 0),
        is_integer(q) and q > 0,
        do: q
  end

  # -- target groups ---------------------------------------------------------------

  @doc "Creature ids in a TargetGroup (groups of groups expanded)."
  def group_members(group_id), do: group_members(group_id, MapSet.new())

  defp group_members(0, _seen), do: []

  defp group_members(group_id, seen) do
    if MapSet.member?(seen, group_id) do
      []
    else
      case Store.get_target_group(group_id) do
        {:ok, group} ->
          members = for i <- 0..6, m = Map.get(group, :"data#{i}", 0), m != 0, do: m

          case Map.get(group, :type) do
            t when t in [1, 9] ->
              members

            t when t in [10, 11] ->
              Enum.flat_map(members, &group_members(&1, MapSet.put(seen, group_id)))

            _ ->
              []
          end

        :error ->
          []
      end
    end
  end

  # -- objectives --------------------------------------------------------------------

  # WorldZones of the Combat Training Room's rooms: Tanking 4819 and 4820, Healing 4821 and 4822.
  @training_zones [4819, 4820, 4821, 4822]

  @doc "The Combat Training Room WorldZone a Support Training quest sends the player to, or nil."
  def support_room(quest_id) do
    with %{} = info <- info(quest_id),
         o when not is_nil(o) <-
           Enum.find(info.objectives, &(&1.type == 17 and &1.data in @training_zones)) do
      o.data
    else
      _ -> nil
    end
  end

  # The room of the quest an objective belongs to (plan/2).
  defp support_room_of(o) do
    case Map.get(o, :quest_id) do
      quest_id when is_integer(quest_id) -> support_room(quest_id)
      _ -> nil
    end
  end

  # The zone ability linked to an objective (BezgelorWorld.Quest.ZoneAbilities), or nil.
  defp zone_ability(o) do
    case Map.get(o, :id) do
      objective_id when is_integer(objective_id) ->
        BezgelorWorld.Quest.ZoneAbilities.spell_for(objective_id)

      _ ->
        nil
    end
  end

  defp tutorial_projector(zone_id) do
    with %{projectors: projectors, factions: factions} <- BezgelorWorld.Tutorial.spec(3460) do
      docking = for {_k, f} <- factions, do: f.zone_docking

      Enum.find_value(projectors, fn p ->
        if p.zone_id == zone_id or (p.zone_id == nil and zone_id in docking), do: p.creature_id
      end)
    else
      _ -> nil
    end
  rescue
    _ -> nil
  end

  # The units of a TargetGroup a click takes the player through (InstancePortal type 1 or 3, the
  # expedition transports): `BezgelorWorld.Zone.PortalPads.clickable_portal?/1`.
  defp transport_units(tg) when tg in [0, nil], do: []

  defp transport_units(tg) do
    tg |> group_members() |> Enum.filter(&BezgelorWorld.Zone.PortalPads.clickable_portal?/1)
  end

  # An EnterZone with no TargetGroup whose zone is, or holds, the zone of an instanced map ("Use the
  # transport ship", 10112: EnterZone 4816 = Evil from the Ether, whose map's zone 4836 lies in it): the
  # open-world portals the instance data lists as entrances (`BezgelorData.Instances.portals/0`, creature
  # 70993 "Transport to Shade") that a click takes the player through. [] when the zone holds no instance.
  defp instance_entrances(zone_id) when is_integer(zone_id) and zone_id > 0 do
    slugs =
      for i <- BezgelorData.Instances.all(),
          z <- i["zone_ids"] || [],
          zone_inside?(z, zone_id, 0),
          do: i["slug"]

    for {creature_id, %{slug: slug, direction: :enter}} <- BezgelorData.Instances.portals(),
        slug in slugs,
        BezgelorWorld.Zone.PortalPads.clickable_portal?(creature_id),
        do: creature_id
  end

  defp instance_entrances(_zone_id), do: []

  defp zone_inside?(zone, zone, _depth), do: true
  defp zone_inside?(_zone, _root, depth) when depth > 12, do: false

  defp zone_inside?(zone, root, depth) do
    case Store.get(:zones, zone) do
      {:ok, %{parent_zone_id: parent}} when is_integer(parent) and parent > 0 ->
        zone_inside?(parent, root, depth + 1)

      _ ->
        false
    end
  end

  defp tutorial_mine(%{id: objective_id}) do
    with %{factions: factions} <- BezgelorWorld.Tutorial.spec(3460) do
      Enum.find_value(factions, fn {_key, f} ->
        Enum.find_value(f.objectives.mines, fn {creature_id, oid} ->
          if oid == objective_id, do: creature_id
        end)
      end)
    else
      _ -> nil
    end
  rescue
    _ -> nil
  end

  # The quest vehicle whose route belongs to objective `o` (vehicle_routes.json `objective_id`), or nil. One
  # boarded from its twin (`boarded_from`: the housing trams) is not in the world: the objective's own units are. Nor
  # is one that takes its rider in the air (`taken_in_air`: the leap of 7414).
  defp boarding_vehicle(%{id: objective_id}) when is_integer(objective_id) do
    Enum.find_value(Store.list(:vehicle_routes), fn
      %{boarded_from: _twin} -> nil
      %{taken_in_air: true} -> nil
      %{objective_id: ^objective_id, creature_id: creature_id} -> creature_id
      _ -> nil
    end)
  end

  defp boarding_vehicle(_o), do: nil

  @doc "What to do for an objective (see the moduledoc)."
  def plan(%{type: type, data: data} = o) do
    tg = Map.get(o, :target_group, 0)
    named = named(data, tg)

    cond do
      # A holdout, whatever the type of its step (a stone of "Sanctuary Enshrined" is a unit to use).
      BezgelorData.QuestHoldouts.about(o.id) != nil ->
        {:holdout, BezgelorData.QuestHoldouts.about(o.id)}

      # The rite on the Bloodfire Altar (5420) goes like one: stand there and fight whoever comes, a countdown and four
      # deaths long. Nothing starts it but being there (BezgelorWorld.Scripts.FightsOfPassage).
      o.id == 7965 ->
        {:holdout, @fights_of_passage}

      # The tutorial's sim-mines: the table's data names the wrong unit; the server credits the
      # objective on the mine (BezgelorWorld.Tutorial.activated/5), so use the mine.
      (mine = tutorial_mine(o)) != nil ->
        {:activate, [mine]}

      # Units used in the order the objective's text gives (ObjectiveRules.activation_order/1,
      # "Recalibrate the ... Stations ... in this order: 4, 2, 5, 1, 3", Bug Zapper 6891): the
      # units in that order, which the bot and the sweep use once each, in turn.
      (order = BezgelorWorld.Quest.ObjectiveRules.activation_order(o)) != nil ->
        {:activate, order}

      # An escort or a watch (BezgelorWorld.Escorts, bez-yvb): the server walks its unit when the
      # player is at the route's start (a watch: near its end); keep beside it until it arrives.
      match?({:ok, _}, BezgelorWorld.Escorts.route(Map.get(o, :id))) ->
        {:ok, route} = BezgelorWorld.Escorts.route(o.id)
        {:escort, route}

      # A colour game: its two steps are done together, by playing it.
      (game = colour_game(Map.get(o, :id))) != nil ->
        {:colour_game, game}

      # A ride (BezgelorWorld.Escorts): board the quest vehicle (ClientVehicleBoard) and stay on to
      # the end of its route.
      # (One that a yes to a question starts stands nowhere to board, the Caravan Kurg 34531: its step is a place too.)
      (vehicle = BezgelorWorld.Escorts.ride_vehicle(Map.get(o, :id))) != nil and
          not match?({:ok, %{asked_by: _}}, BezgelorData.Store.get_vehicle_route(vehicle)) ->
        {:ride, vehicle}

      # An ActivateEntity with no TargetGroup that is no place and that the server credits on a designed unit
      # (ObjectiveRules.designed_use_units/1): "Escape the Diluvian Depths" (11557, A Narrow Escape 6641),
      # whose `data` read as a TargetGroup is Exile wildlife of another continent, is done by using the
      # Ikthian Transport Controls. "Collect Fireflies by jumping through them" (10491) has markers that
      # only show where some of the swarms are.
      type == 5 and tg == 0 and not BezgelorWorld.Quest.ObjectiveRules.location_objective?(o) and
          BezgelorWorld.Quest.ObjectiveRules.designed_use_units(Map.get(o, :id)) != [] ->
        activate(BezgelorWorld.Quest.ObjectiveRules.designed_use_units(o.id), o)

      # Boarding a quest vehicle counts the objective its route belongs to (ObjectiveRules): "Hop on
      # Aexa's Tour Hot Rod" (18912), whose TargetGroup holds only the tour's sights.
      (vehicle = boarding_vehicle(o)) != nil ->
        {:activate, [vehicle]}

      # A zone ability (BezgelorWorld.Quest.ZoneAbilities, e.g. "Call a Greenbough Guardian",
      # QuestObjective 10392 of 6672): the objective is done by casting the linked spell at the
      # objective's units - never by pressing F on them (revision 7).
      (ability = zone_ability(o)) != nil ->
        {:spell, ability, Enum.uniq(named ++ group_members(tg))}

      type in @kill_types ->
        {:kill, [data]}

      # data may be a FactionIdGroup (6577 "Unfortunate Force": group 3513 = faction 1018): the
      # creatures of those factions are the targets, as the server counts a kill
      # (ObjectiveRules.matches?/3).
      type in @kill_group_types ->
        {:kill,
         Enum.uniq(
           group_members(data) ++ BezgelorWorld.Quest.Relations.faction_group_creatures(data)
         )}

      # The units of a kill cluster, as the server counts them (its `data` is no creature).
      type == 15 ->
        {:kill, BezgelorWorld.Quest.KillClusters.units(o)}

      # A reputation threshold ("Raise your Reputation with ...") is the standing itself.
      BezgelorWorld.Quest.ObjectiveRules.reputation_objective?(o) ->
        {:reputation, o.reputation_faction}

      # A trail ("Follow the mist trail"): a unit nothing can use; go to its marker.
      BezgelorWorld.Quest.ObjectiveRules.trail?(o) ->
        location_plan(o)

      # The designed stand-in of audit class `follow_up` ("The cure worked!", 5618) completes with the step
      # before it (QuestLog, bez-83i0).
      BezgelorWorld.Quest.ObjectiveRules.follow_up_stand_in?(o) ->
        {:follows_previous, 0}

      # So does the hidden step after the fight of Capture the Mercenary (5607, objective 8295): its `data` is the
      # Spell4 of retail's script, nothing a player uses (ObjectiveRules.hidden_follow_up?/1).
      BezgelorWorld.Quest.ObjectiveRules.hidden_follow_up?(o) ->
        {:follows_previous, 0}

      # ActivateEntity without data or group: a map marker ("Investigate ..."); or with a trigger volume
      # for data, placed by its QuestDirection ("Leave the Recombination Chamber", ObjectiveRules.volume_data?/1).
      # ... or whose `data` is a unit the client offers nothing on (ObjectiveRules.marker_step?/1).
      type == 5 and tg == 0 and
          (data == 0 or Map.get(o, :volume_area, false) or
             BezgelorWorld.Quest.ObjectiveRules.marker_step?(o)) ->
        location_plan(o)

      # ActivateEntity also counts its TargetGroup (as the client's marker matcher).
      type == 5 and tg != 0 ->
        activate(Enum.uniq(named ++ group_members(tg)), o)

      type in @activate_types and named != [] ->
        activate(named, o)

      type in @activate_group_types ->
        activate(group_members(data), o)

      type == 10 ->
        activate(
          if(creature(data), do: [data], else: group_members(if(data == 0, do: tg, else: data))),
          o
        )

      # A GatherResource the client can use is activated; one it can't (the Fallen
      # Tree: no spell, no prompt) is destroyed by damage, so fight it - unless the
      # quest supplies an item that activates it (see `activate/2`).
      type == 21 and usable?(data) ->
        {:activate, [data]}

      type == 21 and activation_item(o) != nil ->
        {:use_item, activation_item(o), [data]}

      type == 21 ->
        {:kill, [data]}

      type == 28 and tg != 0 ->
        activate(group_members(tg), o)

      type == 32 and tg != 0 ->
        virtual_collect(o, tg)

      type == 3 ->
        {:talk, named}

      type == 18 ->
        {:talk, group_members(data)}

      type == 22 ->
        location_plan(o)

      # The Combat Training Room's rooms are entered through a teleporter (an instance portal).
      type == 17 and data in @training_zones ->
        {:training_room, data}

      # Support Training (10037, 10069-10074) inside the room: no F press - the taunt dummies
      # are engaged with the class's abilities and the healing dummies healed to full
      # (`Bot.support_loop/6`, revision 7).
      (room = support_room_of(o)) != nil ->
        {:support, room, Enum.uniq(named ++ group_members(tg))}

      # The tutorial's projectors: "Right-click the X Projector to continue" is an EnterZone the
      # server credits when the projector is used (BezgelorWorld.Tutorial.activated/5).
      type == 17 and tutorial_projector(data) != nil ->
        {:activate, [tutorial_projector(data)]}

      # An expedition's transport ("Use the transport ship", 9872, 8032 = the transport portals
      # 23765 and 51752 of Auroria): the way into the zone is the click on the transport (the
      # client sends ClientActivateUnitCast with its activate spell). Walking to a marker in the
      # departing zone and reporting the destination (`Bot.zone_place/4`) never enters it: the
      # server ignores the report (ClientZoneChange, "the server has 620").
      type == 17 and transport_units(tg) != [] ->
        {:activate, transport_units(tg)}

      # ... and with no TargetGroup, the entrance portal of the instanced map the zone holds.
      type == 17 and instance_entrances(data) != [] ->
        {:activate, Enum.sort(instance_entrances(data))}

      type == 17 ->
        {:zone, data}

      # A FactionIdGroup TargetGroup names its creatures by faction, as for a kill (8221, 2591 = faction 390).
      type in [11, 13, 35, 36] ->
        {:spell, data,
         Enum.uniq(group_members(tg) ++ BezgelorWorld.Quest.Relations.faction_group_creatures(tg))}

      type == 24 ->
        {:quest, data}

      # CollectItem: use the source (activation gives the item; a creature that
      # isn't used is fought, see Bot.use_loop).
      type == 4 and tg != 0 ->
        activate(group_members(tg), o)

      type == 4 ->
        {:unsupported,
         "CollectItem #{data} without a TargetGroup (gathering, salvage or crafting)"}

      # An audited CompleteEvent can require using its quest unit rather than walking to the marker.
      (units = BezgelorWorld.Quest.ObjectiveRules.event_use_units(o)) != [] ->
        activate(units, o)

      type == 25 and BezgelorWorld.Scripts.HostileNegotiations.handles?(o.id) ->
        {:kill, BezgelorWorld.Scripts.HostileNegotiations.attackers()}

      type == 25 and BezgelorWorld.Scripts.StrangeIdol.handles?(o.id) ->
        {:kill, BezgelorWorld.Scripts.StrangeIdol.attackers()}

      type == 25 and BezgelorWorld.Scripts.BuzzbingOnslaught.handles?(o.id) ->
        {:kill, BezgelorWorld.Scripts.BuzzbingOnslaught.attackers()}

      type == 25 and BezgelorWorld.Scripts.HoldTheLine.handles?(o.id) ->
        {:kill, BezgelorWorld.Scripts.HoldTheLine.attackers()}

      # CompleteEvent: an event the server doesn't run is stood in for by its map marker.
      type == 25 and o[:locations] not in [nil, []] and
          BezgelorWorld.Quest.ObjectiveRules.event_stand_in?(o) ->
        location_plan(o)

      # ... and with no marker either, it follows the step before it (QuestLog).
      type == 25 and BezgelorWorld.Quest.ObjectiveRules.paired_event?(o) ->
        {:follows_previous, data}

      type == 25 ->
        {:event, data}

      type in [33, 38] ->
        {:unsupported, "tradeskill objective (type #{type})"}

      true ->
        {:unsupported, "objective type #{type}, data #{data}, TargetGroup #{tg}"}
    end
  end

  # How to use `targets` for an objective: activate them when the client can (an
  # activate spell or a prompt), else the item the quest supplies for exactly this
  # kind of unit (`{:use_item, item_id, targets}`, see `activation_item/1`), else
  # activate them anyway (a unit that can be used in no other way is fought).
  defp activate([], _o), do: {:activate, []}

  defp activate(targets, o) do
    cond do
      Enum.any?(targets, &usable?/1) -> {:activate, targets}
      (item = activation_item(o)) != nil -> {:use_item, item, targets}
      true -> {:activate, targets}
    end
  end

  # The item a quest supplies to activate the units of an objective: one of the
  # quest-gated items nothing else supplies (`BezgelorData.Store.quest_activation_items/1`,
  # given on accept; a design, docs/design/designed-values.md, Quests).
  defp activation_item(o) do
    case Map.get(o, :quest_id) do
      id when is_integer(id) ->
        case Store.quest_activation_items(id) do
          [item | _] -> item
          [] -> nil
        end

      _ ->
        nil
    end
  end

  defp named(data, tg) do
    cond do
      data != 0 and creature(data) != nil and data != tg -> [data]
      tg != 0 -> group_members(tg)
      data != 0 -> group_members(data)
      true -> []
    end
  end

  # VirtualCollect: from a vendor (buy), objects (activate) or monsters (kill). A group can hold
  # both kinds ("The Truth Comes Out": the Crowe to fight and the Slush Keg to use): the usable
  # members are activated and the rest fought, in one plan.
  defp virtual_collect(o, tg) do
    members = group_members(tg)

    case purchases(o, members) do
      [_ | _] = buys -> {:buy, buys}
      [] -> {:mixed, Enum.filter(members, &usable?/1), Enum.reject(members, &usable?/1)}
    end
  end

  # What a vendor of the group sells that is the objective's virtual item: [{vendor, index, item_id}].
  defp purchases(o, members) do
    for cid <- members,
        {:ok, %{items: items}} <- [vendor_stock(cid)],
        item <- items,
        BezgelorWorld.Quest.ObjectiveRules.purchase_matches?(
          o,
          item.item_id,
          BezgelorWorld.Quest.Relations.target_groups(cid)
        ),
        do: {cid, item.index, item.item_id}
  end

  defp vendor_stock(creature_id) do
    with :error <- Store.get_entity_vendor(creature_id),
         do: BezgelorWorld.Vendor.stock(creature_id)
  end

  @doc """
  A reason this whole quest is covered elsewhere and the sweep doesn't drive it, or nil. Data, not
  ids: a quest whose objectives enter a Combat Training Room (an EnterZone into one of its rooms)
  is played by the room's own session test, and its other objectives only work inside the instance.
  """
  def covered_elsewhere(quest_id) do
    with %{} = info <- info(quest_id),
         {:training_room, zone} <-
           Enum.find_value(info.objectives, fn o ->
             match?({:training_room, _}, plan(o)) && plan(o)
           end) do
      "Combat Training Room #{zone}: covered by training_room_session_test"
    else
      _ -> nil
    end
  end

  @doc """
  The earlier objective a sequential objective (QuestObjective flags 0x02) still waits for, as
  `{index, objective}`, or nil. The client reads the same flag; the server counts a sequential
  objective only once every required (not optional) objective before it is done
  (`BezgelorWorld.Quest.QuestLog.can_update?/4`), and puts its quest ability on the tracker only
  then (`BezgelorWorld.Quest.Abilities.wanted/1`). `progress` is the quest's progress list.
  """
  def waits_on(info, progress, index) do
    objective = Enum.at(info.objectives, index)

    if objective != nil and Info.sequential?(objective) do
      info.objectives
      |> Enum.take(index)
      |> Enum.with_index()
      |> Enum.find_value(fn {o, i} ->
        if not Info.optional?(o) and Enum.at(progress, i, 0) < Info.max_progress(o), do: {i, o}
      end)
    end
  end

  @doc """
  Can the creature be used, with or without an activate spell? A unit with
  activation text but no spell ("Collecting" on a Murdered Aurin) is pressed F on, and so is one that starts a holdout
  by being used and has neither (the Torine Trialstone, 40981).
  """
  def usable?(creature_id) do
    activatable?(creature_id) or starts_holdout?(creature_id) or
      BezgelorWorld.Quest.ObjectiveRules.press_collectable?(creature_id) or
      case creature(creature_id) do
        nil -> false
        c -> Map.get(c, :localizedTextIdActivateSpellText, 0) != 0
      end
  end

  defp starts_holdout?(creature_id),
    do: Enum.any?(BezgelorData.QuestHoldouts.all(), &(&1.start == {:use, creature_id}))

  @doc """
  Does the bot follow a use of the creature with ClientEntityInteract (0x24)? Yes, except for a
  clickable portal (InstancePortal type 1 or 3, the expedition transports): the client offers the
  click for those and sends the activate spell or ClientActivateUnit, never 0x24 (WildStar64.exe
  0x14039d4a0; the portal fix of 454958773).
  """
  def interact_after_use?(creature_id),
    do: not BezgelorWorld.Zone.PortalPads.clickable_portal?(creature_id)

  @doc "The Spell4 an item casts when used (its ItemSpecial's `spell4IdOnActivate`), or nil."
  def item_use_spell(item_id) do
    case Store.get_item_special(item_id) do
      %{spell4IdOnActivate: spell} when is_integer(spell) and spell > 0 -> spell
      _ -> nil
    end
  end

  @doc "Does the creature have an activate spell (an object to use)?"
  def activatable?(creature_id) do
    case creature(creature_id) do
      nil -> false
      c -> Enum.any?(0..3, &(Map.get(c, :"spell4IdActivate0#{&1}", 0) != 0))
    end
  end

  defp location_plan(o) do
    case locations(o) do
      [] -> {:unsupported, "location objective without a map marker"}
      places -> {:location, places}
    end
  end

  @doc """
  The height a client stands at to run or jump through the pass-through unit (creature
  `creature_id` spawned at `position`, `BezgelorWorld.Quest.ObjectiveRules.pass_through_unit?/1`)
  in `world_id`, for objective `o`. Its spawn point is often no place a player can be: the Primal
  Manifestations' lie 4.7 to 5.1 m under the walkway (player report 60), the stasis-field
  soldiers float 3 to 6 m up. A target that an objective's means reaches
  (`BezgelorWorld.Quest.ObjectiveRules.means_target?/1`) is met at its spawn point's own height.
  For any other unit, in order: a marker of the objective's QuestDirection in the unit's column
  (the walkway: WorldLocation2 51698 to 51700 above the manifestations), the terrain under the
  unit when it is within the column's reach, the spawn point's own height.
  """
  def pass_through_height(world_id, creature_id, {x, y, z}, o) do
    radius = BezgelorWorld.Zone.PassThrough.radius(creature_id)
    reach = BezgelorWorld.Zone.PassThrough.height()

    marker =
      with %{id: id} <- o,
           {:ok, row} <- Store.get_quest_objective(id) do
        for location <- Store.quest_direction_locations(Map.get(row, :questDirectionId) || 0),
            {:ok, l} <- [Store.get_world_location(location)],
            l.worldId == world_id,
            :math.sqrt((l.position0 - x) ** 2 + (l.position2 - z) ** 2) <= radius,
            abs(l.position1 - y) <= reach,
            do: l.position1 * 1.0
      else
        _ -> []
      end

    ground = BezgelorData.Terrain.height_at(world_id, x, z)

    cond do
      # Touched, not passed above or below (`Zone.PassThrough`): a Ripe Bingberry.
      BezgelorWorld.Quest.ObjectiveRules.means_target?(creature_id) -> y
      marker != [] -> hd(marker)
      is_number(ground) and abs(ground - y) <= reach -> ground
      true -> y
    end
  end

  @doc "An objective's WorldLocation2 markers: [{world_id, position}]."
  def locations(o) do
    for id <- Map.get(o, :locations, []),
        {:ok, l} <- [Store.get_world_location(id)],
        do: {l.worldId, {l.position0 * 1.0, l.position1 * 1.0, l.position2 * 1.0}}
  end

  @doc """
  A place in WorldZone `zone_id` of the world, and the WorldZone the client reports on arriving there:
  `{position, reported_zone}` or nil. The client reports the innermost zone it stands in (a ClientZoneChange
  names a leaf, and the server counts its parents: `BezgelorWorld.Zone.PlayerQuests.zone_entered/4`), so the
  place may be anywhere inside the zone. In order:

    * a WorldLocation2 marker in the zone or in a zone inside it ("Exo-Lab 79", WorldZone 1263, has no marker of
      its own and 41 in its corridors), preferring the markers the objective's QuestDirection leads through;
    * the zone's exit marker (`worldLocation2IdExit`);
    * a spawn whose area is the zone or inside it.
  """
  def place_in_zone(world_id, zone_id, objective \\ %{}) do
    inside = zone_markers(world_id, zone_id)
    directed = for id <- Map.get(objective, :direction, []), l <- inside, l.id == id, do: l

    case directed ++ inside do
      [l | _] ->
        {{l.position0 * 1.0, l.position1 * 1.0, l.position2 * 1.0}, l.worldZoneId}

      [] ->
        exit_marker(world_id, zone_id) || spawn_in_zone(world_id, zone_id)
    end
  end

  defp exit_marker(world_id, zone_id) do
    with {:ok, %{exit_location_id: id}} when id not in [nil, 0] <- Store.get(:zones, zone_id),
         {:ok, %{worldId: ^world_id} = l} <- Store.get_world_location(id) do
      {{l.position0 * 1.0, l.position1 * 1.0, l.position2 * 1.0},
       Map.get(l, :worldZoneId) || zone_id}
    else
      _ -> nil
    end
  end

  defp spawn_in_zone(world_id, zone_id) do
    live =
      for {_cid, spawns} <- spawns(world_id),
          sp <- spawns,
          sp.live,
          sp.area_id not in [0, nil],
          within_zone?(sp.area_id, zone_id),
          do: {sp.position, sp.area_id}

    case live do
      [place | _] ->
        place

      [] ->
        # A designed spawn the zone makes, even if its row is not marked live here.
        Enum.find_value(spawns(world_id), fn {_cid, spawns} ->
          Enum.find_value(spawns, fn sp ->
            if sp.area_id not in [0, nil] and within_zone?(sp.area_id, zone_id),
              do: {sp.position, sp.area_id}
          end)
        end)
    end
  end

  # WorldLocation2 markers of the world that are in `zone_id` or a zone inside it, nearest the zone first.
  defp zone_markers(world_id, zone_id) do
    cached({:zone_markers, world_id, zone_id}, fn ->
      world_id
      |> Store.get_world_locations_for_world()
      |> Enum.filter(
        &(Map.get(&1, :worldZoneId, 0) not in [0, nil] and within_zone?(&1.worldZoneId, zone_id))
      )
      |> Enum.sort_by(&{&1.worldZoneId != zone_id, &1.id})
    end)
  end

  @doc """
  The worlds that hold a marker of WorldZone `zone_id` or of a zone inside it, from the data (not the worlds
  the run has visited): Southern Wilderrun 1405 is in world 22 through its child zones 1403 and 1492, so a run
  that starts in Thayd (world 51) still finds it there. Sorted; cached.
  """
  def zone_worlds(zone_id) do
    cached({:zone_worlds, zone_id}, fn ->
      zones =
        for %{id: id} <- Store.list(:zones), id == zone_id or within_zone?(id, zone_id), do: id

      zones
      |> Enum.flat_map(&Store.get_world_locations_for_zone/1)
      |> Enum.map(& &1.worldId)
      |> Enum.uniq()
      |> Enum.sort()
    end)
  end

  @doc "Is WorldZone `zone` the zone `ancestor` or inside it (parentZoneId chain)?"
  def within_zone?(zone, ancestor), do: within_zone?(zone, ancestor, 0)

  defp within_zone?(zone, ancestor, _depth) when zone == ancestor, do: true
  defp within_zone?(0, _ancestor, _depth), do: false
  defp within_zone?(_zone, _ancestor, 16), do: false

  defp within_zone?(zone, ancestor, depth) do
    case Store.get(:zones, zone) do
      {:ok, %{parent_zone_id: parent}} when is_integer(parent) and parent > 0 ->
        within_zone?(parent, ancestor, depth + 1)

      _ ->
        false
    end
  end

  @doc """
  How far from its spawn a creature can be found: the reach of its spline patrol (Farmer Horato, 30319, walks a
  spline 200 units long; the quest he gives is offered along it), 0 for a creature that stands still.
  """
  def patrol_radius(world_id, creature_id, position) do
    with {:ok, %{spline_id: spline_id}} <-
           Store.find_entity_spline(world_id, creature_id, position),
         [_ | _] = nodes <- Store.get_spline_nodes(spline_id) do
      nodes
      |> Enum.map(
        &distance(position, {&1.position0 * 1.0, &1.position1 * 1.0, &1.position2 * 1.0})
      )
      |> Enum.max()
    else
      _ -> 0.0
    end
  end

  @doc """
  The WorldZone at a point, as the client would report it (it reads its map;
  here: the area of the nearest spawn within 300 units), or nil.
  """
  def area_at(world_id, position) do
    points =
      cached({:areas, world_id}, fn ->
        for {_cid, spawns} <- spawns(world_id),
            sp <- spawns,
            sp.area_id not in [0, nil],
            do: {sp.position, sp.area_id}
      end)

    case Enum.min_by(points, fn {p, _} -> distance(p, position) end, fn -> nil end) do
      {p, area} -> if distance(p, position) <= 300, do: area
      nil -> marker_area(world_id, position)
    end
  end

  # An instanced map has no capture spawns with an area (the Blue Sparrow of world 1232 holds designed
  # spawns only): the WorldZone of the nearest WorldLocation2 marker of the world within 300 units.
  defp marker_area(world_id, {_, _, _} = position) do
    points =
      cached({:marker_areas, world_id}, fn ->
        for l <- BezgelorData.Store.get_world_locations_for_world(world_id),
            is_integer(l.worldZoneId) and l.worldZoneId > 0,
            do: {{l.position0, l.position1, l.position2}, l.worldZoneId}
      end)

    case Enum.min_by(points, fn {p, _} -> distance(p, position) end, fn -> nil end) do
      {p, area} -> if distance(p, position) <= 300, do: area
      nil -> nil
    end
  end

  defp marker_area(_world_id, _position), do: nil

  @doc """
  Content readiness, from the tables and spawn lists alone: for each quest
  offered in `worlds` up to `max_level` that a character of `faction` can take
  (no tradeskill quests, dailies or contracts), what can't work whatever the
  server does - a receiver or an objective's creatures with no spawn in any
  world, objective types nothing drives. `[{quest_id, level, title, [issue]}]`.
  """
  def readiness(worlds, max_level, faction) do
    enum = if faction == 167, do: 0, else: 1

    all_worlds =
      Enum.map(BezgelorData.Store.get_all_spawn_zones(), & &1.world_id) ++
        Enum.map(BezgelorData.Instances.all(), & &1["world_id"])

    worlds
    |> Enum.flat_map(&Map.keys(quests_offered(&1)))
    |> Enum.uniq()
    |> Enum.map(&{&1, info(&1)})
    |> Enum.reject(fn {_q, i} -> i == nil end)
    |> Enum.filter(fn {_q, i} ->
      f = &BezgelorWorld.Quest.Info.field(i, &1)

      f.(:conLevel) <= max_level and f.(:questPlayerFactionEnum) in [enum, 2] and f.(:type) != 5 and
        f.(:questRepeatPeriodEnum) == 0 and not BezgelorWorld.Quest.Info.contract?(i)
    end)
    |> Enum.map(fn {q, i} ->
      receivers = BezgelorWorld.Quest.Relations.receivers(q)

      spawned? = fn ids ->
        Enum.any?(all_worlds, fn w -> Enum.any?(spawns_of(w, ids), fn {_c, sp} -> sp.live end) end)
      end

      receiver_issue =
        if receivers != [] and not spawned?.(receivers) and
             not BezgelorWorld.Quest.Info.communicator_received?(i),
           do: ["receiver #{inspect(receivers)} has no spawn"],
           else: []

      objective_issues =
        for o <- i.objectives, issue = objective_issue(o, spawned?), issue != nil, do: issue

      {q, BezgelorWorld.Quest.Info.field(i, :conLevel), title(q),
       receiver_issue ++ objective_issues}
    end)
    |> Enum.sort_by(fn {q, level, _, _} -> {level, q} end)
  end

  defp objective_issue(o, spawned?) do
    hidden? = Bitwise.band(o.flags, 0x08) != 0

    case plan(o) do
      {kind, []} when kind in [:kill, :activate, :talk] ->
        "objective #{o.id} (type #{o.type}): no creatures named"

      {kind, ids} when kind in [:kill, :activate, :talk] ->
        if spawned?.(ids),
          do: nil,
          else:
            "objective #{o.id} (type #{o.type}): #{inspect(Enum.take(ids, 4))} have no spawn the server makes"

      # Quest abilities are put on the tracker by the server (Quest.Abilities).
      {:spell, _spell, _} ->
        nil

      {:event, data} ->
        if Map.has_key?(BezgelorWorld.PublicEvent.Definitions.all(), data),
          do: nil,
          else: "objective #{o.id}: CompleteEvent #{data} (no public event, no map marker)"

      {:unsupported, reason} ->
        if hidden?, do: nil, else: "objective #{o.id}: #{reason}"

      _ ->
        nil
    end
  end

  @doc """
  The Eldan Teleporter (`BezgelorWorld.Teleporters`) a walk from `from` to `to` has to take, or nil: a pad on this
  side of the door, with the target on the floor of its other end (within 60 units in height of it, 50 or more away
  from the pad's own height, and within 500 sideways of the other end): a lab under the hillside is behind its door
  even when the straight line is short, and a place elsewhere on the surface is not. `tried` are the pads already
  stepped on in this journey. A pad is taken only when its far end is nearer the target than the bot is
  (`door_candidates/5`): a door that leads away from the target is never a way to it.
  """
  def door(world_id, from, to, tried \\ MapSet.new()) do
    world_id
    |> BezgelorWorld.Teleporters.for_world()
    |> door_candidates(world_id, from, to, tried)
    |> Enum.min_by(&distance(from, &1.position), fn -> nil end)
  end

  @doc """
  The pads of `pads` (Eldan Teleporter records: `id`, `position`, `to.position`, `to.world_id`) that
  `door/4` may take from `from` towards `to`, with `tried` pads excluded. Pure, so it can be tested
  without the client tables.
  """
  def door_candidates(pads, world_id, from, to, tried \\ MapSet.new()) do
    {tx, ty, tz} = to

    Enum.filter(pads, fn t ->
      {ox, oy, oz} = t.to.position
      {_, py, _} = t.position

      t.to.world_id == world_id and not MapSet.member?(tried, t.id) and
        distance(t.to.position, to) < distance(from, to) and
        distance(from, t.position) < distance(from, t.to.position) and
        distance(from, t.position) < distance(from, to) + 150 and
        abs(ty - oy) <= 60 and abs(ty - py) >= 50 and
        :math.sqrt((tx - ox) ** 2 + (tz - oz) ** 2) <= 500
    end)
  end

  @doc "Distance between two points."
  def distance({a, b, c}, {x, y, z}), do: :math.sqrt((a - x) ** 2 + (b - y) ** 2 + (c - z) ** 2)

  defp cached(key, fun) do
    case :persistent_term.get({__MODULE__, key}, nil) do
      nil ->
        value = fun.()
        :persistent_term.put({__MODULE__, key}, value)
        value

      value ->
        value
    end
  end
end
