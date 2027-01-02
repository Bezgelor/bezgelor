defmodule BezgelorWorld.Progress.Engine do
  @moduledoc """
  What a character's progression does with an event or a command (pure).

  The state (`t:t/0`) holds a character's achievements, titles and reputation
  (`BezgelorWorld.Progress.Achievements`, `Titles`, `Reputation`) and the few
  facts about the character that achievement prerequisites read. `handle/3`
  takes a published event (see `BezgelorWorld.Progress`) and `command/3` an
  admin or GM command; both return the new state and a list of **effects** for
  `BezgelorWorld.Progress.Effects` to carry out:

      {:send, packet}                  to the player's connection
      {:save_achievements, rows} | {:delete_achievement, id}
      {:save_titles, rows} | {:save_active_title, id}
      {:save_reputation, faction, amount} | {:delete_reputation, faction}
      {:zone_title, title_id}          the zone shows the new active title
      {:realm_first, achievement_id}   announce if nobody completed it before
      {:realm_first_claim, first_id, achievement_id, at}
                                       award "Realm First" first_id if nobody completed
                                       achievement_id before the character did, at `at`
      {:log, level, message} | {:telemetry, name, measurements, metadata}

  Events cascade inside one call: completing an achievement can grant a title,
  a title raises the "titles owned" count, a reputation gain that crosses a
  level is itself an event. They are handled in order, so one call settles it
  all.
  """

  alias BezgelorProtocol.Packets.World.{
    ServerAchievementUpdate,
    ServerReputationUpdate,
    ServerTitleSet,
    ServerTitleUpdate
  }

  alias BezgelorData.{AchievementIndex, Housing}
  alias BezgelorWorld.Lore.Events, as: LoreEvents

  alias BezgelorWorld.Progress.{
    Achievements,
    KillZones,
    Reputation,
    ReputationOverrides,
    ScriptedAwards,
    Targets,
    Titles
  }

  alias BezgelorWorld.Spell.{Prerequisite, Unit}

  @type t :: %{
          character_id: integer(),
          name: String.t(),
          character: map(),
          achievements: Achievements.t(),
          titles: Titles.t(),
          reputation: Reputation.amounts(),
          lore: map()
        }

  # BezgelorData title ids granted by Achievement.tbl are 14-bit
  @max_title 0x3FFF

  @doc """
  A state from what the store loaded (`BezgelorWorld.Progress.Store.loaded()`).
  `character` carries `:level, :race, :class, :faction_id, :active_path, :world_id, :world_zone_id`.
  """
  @spec new(integer(), String.t(), map(), map()) :: t()
  def new(character_id, name, character, loaded) do
    %{
      character_id: character_id,
      name: name,
      character: character,
      achievements: Achievements.new(loaded.achievements),
      titles: Titles.new(loaded.titles, loaded.active_title),
      reputation: loaded.reputations,
      lore: LoreEvents.new(Map.get(loaded, :lore, %{}))
    }
  end

  # ---------------------------------------------------------------------------
  # Events
  # ---------------------------------------------------------------------------

  @doc "Handle one published event (and what it sets off). Returns `{state, effects}`."
  @spec handle(t(), tuple(), DateTime.t()) :: {t(), [tuple()]}
  def handle(state, event, now), do: run(state, [event], now, [])

  defp run(state, [], _now, effects), do: {state, effects}

  defp run(state, [event | rest], now, effects) do
    {state, more_effects, follow_ups} = event(state, event, now)
    run(state, rest ++ follow_ups, now, effects ++ more_effects)
  end

  # Lore and exploration (datacubes, the Galactic Archive, the zone map,
  # zone tutorials) see every event first; then the core handling.
  defp event(state, event, now) do
    {state, lore_effects, lore_ups} = LoreEvents.handle(state, event, now)
    {state, effects, ups} = core_event(state, event, now)
    {state, lore_effects ++ effects, lore_ups ++ ups}
  end

  # Update the facts prerequisites read, then count the event.
  defp core_event(state, {:level, level} = event, now) do
    state = put_character(state, :level, level)
    count(state, event, now)
  end

  defp core_event(state, {:zone_entered, zone_ids, world_id} = event, now) do
    state =
      state
      |> put_character(:world_id, world_id)
      |> put_character(:world_zone_id, List.first(zone_ids))

    count(state, event, now)
  end

  defp core_event(state, {:path_changed, path}, _now),
    do: {put_character(state, :active_path, path), [], []}

  # The tradeskill tiers (`%{tradeskill_id => tier}`) Prerequisite type 19 reads. Every tier up to
  # the one reached also counts for its tier achievement (type 37, value 1, so a repeat changes
  # nothing): Cooking is given, not learned ("Cooking", 2708, TradeskillTier 65), and a character
  # that learned a tradeskill before tiers were counted is credited when the tiers are next sent
  # (tracker start, BezgelorWorld.Progress.start_tracker/2).
  defp core_event(state, {:tradeskill_tiers, tiers} = event, now),
    do: count(put_character(state, :tradeskills, tiers), event, now)

  # A kill and where it happened, `{world_id, world_zone_id}`: the kill, and the reputation of
  # that place (`KillZones`).
  defp core_event(state, {:kill, creature_id, creature_faction, {world_id, world_zone_id}}, now) do
    {state, effects, follow_ups} = core_event(state, {:kill, creature_id, creature_faction}, now)

    gains =
      for {faction, amount, cap} <-
            Reputation.kill_gains(
              creature_faction || 0,
              state.character[:faction_id] || 0,
              KillZones.factions(world_id, world_zone_id)
            ),
          do: {:reputation_gain, faction, amount, {:kill, creature_id}, [cap: cap]}

    {state, effects, follow_ups ++ gains}
  end

  defp core_event(state, {:kill, creature_id, _creature_faction} = event, now) do
    {state, effects, follow_ups} = count(state, event, now)

    awards = for id <- ScriptedAwards.for_kill(creature_id), do: {:scripted_grant, id}

    standings =
      for {faction, amount} <- ReputationOverrides.for_kill(creature_id),
          do: {:reputation_override, faction, amount}

    {state, effects, follow_ups ++ awards ++ standings}
  end

  # A standing with a faction the reputation window does not track (`ReputationOverrides`): kept as
  # the character's reputation with it, and told to the client by the zone (ServerReputationOverrideAdd,
  # through `{:zone_reputation, ...}`). Set once: a standing the character holds stays as it is.
  # Each kill shows the faction's story panel, if it has one (the Skeech "cautiously avoiding you").
  defp core_event(state, {:reputation_override, faction, amount}, _now) do
    panel = for p <- [ReputationOverrides.panel(faction)], p != nil, do: {:send, p}

    if Map.has_key?(state.reputation, faction) do
      {state, panel, []}
    else
      {%{state | reputation: Map.put(state.reputation, faction, amount)},
       [
         {:save_reputation, faction, amount},
         {:zone_reputation, faction, amount},
         {:log, :info,
          "[Reputation] #{state.name}: standing #{amount} with #{Reputation.name(faction)} (#{faction}), an override"}
       ] ++ panel, []}
    end
  end

  defp core_event(state, {:quest_complete, quest_id} = event, now) do
    {state, effects, follow_ups} = count(state, event, now)
    awards = for id <- ScriptedAwards.for_quest_complete(quest_id), do: {:scripted_grant, id}
    {state, effects, follow_ups ++ awards}
  end

  # An achievement the retail scripts awarded (`ScriptedAwards`): completed at once, as a GM grant is,
  # unless the character has it.
  defp core_event(state, {:scripted_grant, id}, now) do
    case Achievements.grant(state.achievements, id, now) do
      {_, {:error, _reason}} -> {state, [], []}
      {achievements, change} -> achieved(%{state | achievements: achievements}, [change])
    end
  end

  # One checklist row of a scripted achievement (a script's `{:award, player, id, bit}`): the
  # Ancient Tower's consoles each tick one row of "Tower Control Panels" (3362).
  defp core_event(state, {:scripted_bit, id, bit}, now) when bit in 0..31 do
    if Achievements.completed?(state.achievements, id) do
      {state, [], []}
    else
      data0 = get_in(state.achievements.rows, [id, :data0]) || 0

      case Achievements.set_progress(
             state.achievements,
             id,
             Bitwise.bor(data0, Bitwise.bsl(1, bit)),
             now
           ) do
        {_, {:error, _reason}} -> {state, [], []}
        {achievements, change} -> achieved(%{state | achievements: achievements}, [change])
      end
    end
  end

  # One step of a scripted counter (`ScriptedAwards.for_touch/1`, Achievement type 12 with a
  # `value`): the stored count goes up by one and completes the achievement at its value.
  defp core_event(state, {:scripted_step, id}, now) do
    if Achievements.completed?(state.achievements, id) do
      {state, [], []}
    else
      count = get_in(state.achievements.rows, [id, :data0]) || 0

      case Achievements.set_progress(state.achievements, id, count + 1, now) do
        {_, {:error, _reason}} -> {state, [], []}
        {achievements, change} -> achieved(%{state | achievements: achievements}, [change])
      end
    end
  end

  # A spell's AchievementAdvance effect hit the player (Spell4Effects type 0x5C: dataBits00 the
  # achievement, dataBits01 the progress): "Snow Smash" (3504) from the Northern Wilds
  # avalanche, "Spines of Doom" (4217, value 15), the emotes at capital NPCs (4778-4791). The
  # stored count goes up by the progress and completes the achievement at its `value` (at one
  # when it has none).
  defp core_event(state, {:achievement_advance, id, amount}, now) do
    if Achievements.completed?(state.achievements, id) do
      {state, [], []}
    else
      count = get_in(state.achievements.rows, [id, :data0]) || 0

      case Achievements.set_progress(state.achievements, id, count + amount, now) do
        {_, {:error, _reason}} -> {state, [], []}
        {achievements, change} -> achieved(%{state | achievements: achievements}, [change])
      end
    end
  end

  # A Challenge reward track finished. Its achievements ask for the track's world (`AchievementTypes`, type 129), and the
  # last reward can be claimed anywhere: for this event the place is the track's.
  defp core_event(state, {:reward_track_finished, _rewards, world_id} = event, now)
       when is_integer(world_id) do
    here = Map.get(state.character, :world_id)
    {state, effects, follow_ups} = count(put_character(state, :world_id, world_id), event, now)
    {put_character(state, :world_id, here), effects, follow_ups}
  end

  # A track whose challenges lie in several worlds has no place, and no achievement asks for it.
  defp core_event(state, {:reward_track_finished, _rewards, nil}, _now), do: {state, [], []}

  defp core_event(state, {:title_grant, title_id}, _now), do: grant_title(state, title_id)

  # The titles of what a character has already reached (`Zone.PlayerPaths`), sent at each map entry.
  # Only one with no record is given: one it holds stays, and one that was taken away stays away.
  # They go to the client as one list, as in `:grant_all_titles`.
  defp core_event(state, {:titles_due, ids}, _now) do
    case Enum.filter(ids, &(Titles.exists?(&1) and not Titles.recorded?(state.titles, &1))) do
      [] ->
        {state, [], []}

      missing ->
        titles = Enum.reduce(missing, state.titles, &elem(Titles.add(&2, &1), 0))

        granted =
          for id <- missing,
              do:
                {:telemetry, [:bezgelor, :title, :granted], %{count: 1},
                 %{character_id: state.character_id, title_id: id}}

        {%{state | titles: titles},
         [
           {:save_titles, Enum.filter(Titles.rows(titles), &(&1.title_id in missing))},
           {:send, titles_packet(titles)},
           {:log, :info,
            "[Title] #{state.name} gained titles #{inspect(missing, limit: :infinity)} of levels reached before"}
         ] ++ granted, [{:title_count, Titles.owned_count(titles)}]}
    end
  end

  # The zone asks for the standing with a faction (a quest with a reputation
  # objective was accepted).
  defp core_event(state, {:reputation_sync, faction}, _now),
    do: {state, [{:zone_reputation, faction, Map.get(state.reputation, faction, 0.0)}], []}

  defp core_event(state, {:reputation_gain, faction, amount, source}, now),
    do: core_event(state, {:reputation_gain, faction, amount, source, []}, now)

  defp core_event(state, {:reputation_gain, faction, amount, source, opts}, _now),
    do: reputation_gain(state, faction, amount, source, opts)

  # What a quest gives that no table has (`Quest.Info.unlisted_reputations/1`), for a character without any amount with
  # the faction: at the hand-in, and at a zone change for who handed it in before. Retail had a condition for the
  # latter (Prerequisites 28614: reputation with 1240 below 0 and 6424 completed).
  defp core_event(state, {:reputation_owed, faction, amount}, _now) do
    if Map.has_key?(state.reputation, faction),
      do: {state, [], []},
      else: reputation_gain(state, faction, amount, :quest, [])
  end

  # Achievements made of achievements (type 7) for a character that completed the parts
  # before the rule existed: every completed one is counted once (idempotent).
  defp core_event(state, {:achievement_sync}, now) do
    probes =
      for id <- Achievements.completed_ids(state.achievements), do: {:achievement, id, 0, 1}

    count_probes(state, probes, now)
  end

  defp core_event(state, event, now), do: count(state, event, now)

  # The achievement criteria an event feeds.
  defp count(state, event, now) do
    count_probes(state, probes(event), now)
  end

  defp count_probes(state, [], _now), do: {state, [], []}

  defp count_probes(state, probes, now) do
    {achievements, changes} =
      Achievements.apply_probes(state.achievements, probes, meets_fun(state), now)

    state = %{state | achievements: achievements}
    achieved(state, changes)
  end

  # Persist and send the changed rows; reward each completion.
  defp achieved(state, []), do: {state, [], []}

  defp achieved(state, changes) do
    rows = Enum.map(changes, &Achievements.stored_entry(&1.id, &1.row))

    # The client adds a completed row's points each time it is sent one, so a row that was
    # complete before this change (a GM or portal edit of its counter) is saved, not sent (#2211).
    # Of the rest, a tier waits while the tier below it is counting (`Achievements.client_entries/2`).
    told_ids = for c <- changes, c.completed? or c.row.completed_at == nil, do: c.id
    told = Achievements.client_entries(state.achievements, told_ids)
    sends = if told == [], do: [], else: [{:send, %ServerAchievementUpdate{achievements: told}}]
    effects = [{:save_achievements, rows} | sends]

    Enum.reduce(changes, {state, effects, []}, fn
      %{completed?: false}, acc ->
        acc

      %{completed?: true} = change, {state, effects, follow_ups} ->
        {state, more, ups} = completed(state, change)
        {state, effects ++ more, follow_ups ++ ups}
    end)
  end

  defp completed(state, %{id: id, def: definition, row: row}) do
    points = Achievements.points(state.achievements)

    effects = [
      {:log, :info,
       "[Achievement] #{state.name} completed achievement #{id} (#{definition.points} points, #{points} in all)"},
      {:telemetry, [:bezgelor, :achievement, :completed], %{points: definition.points},
       %{character_id: state.character_id, achievement_id: id, type_id: definition.type_id}}
    ]

    # Tradeskill achievements reward talent points and schematics
    # (TradeskillAchievementReward; BezgelorWorld.Tradeskills.achievement_reward/2)
    effects = effects ++ [{:tradeskill_reward, id}]

    # type 116 is "Realm First: ..." (announced to the realm when nobody completed it before)
    effects = if definition.type_id == 116, do: effects ++ [{:realm_first, id}], else: effects

    # The "Realm First" achievements for this one: others' completions are in the store
    claims = for first <- AchievementIndex.realm_firsts(id), do: {:realm_first_claim, first, id, row.completed_at}
    effects = effects ++ claims

    title_ups =
      if definition.title_id in [0, nil] or definition.title_id > @max_title,
        do: [],
        else: [{:title_grant, definition.title_id}]

    # (the Galactic Archive opens entries for some achievements)
    {state, effects, title_ups ++ [{:achievement_completed, id}]}
  end

  # TitleManager.AddTitle
  defp grant_title(state, title_id) do
    case Titles.add(state.titles, title_id) do
      {titles, {:error, :unknown_title}} ->
        {%{state | titles: titles},
         [
           {:log, :warning,
            "[Title] #{state.name}: title #{title_id} is not in CharacterTitle.tbl"}
         ], []}

      {titles, {:already_owned, _}} ->
        {%{state | titles: titles},
         [{:send, %ServerTitleUpdate{title_id: title_id, already_owned: true}}], []}

      {titles, {_added_or_restored, _}} ->
        state = %{state | titles: titles}

        effects = [
          {:save_titles, Titles.rows(titles) |> Enum.filter(&(&1.title_id == title_id))},
          {:send, %ServerTitleUpdate{title_id: title_id}},
          {:log, :info, "[Title] #{state.name} gained title #{title_id}"},
          {:telemetry, [:bezgelor, :title, :granted], %{count: 1},
           %{character_id: state.character_id, title_id: title_id}}
        ]

        {state, effects, [{:title_count, Titles.owned_count(titles)}]}
    end
  end

  # ReputationManager.UpdateReputation, with the client's tracking rules.
  defp reputation_gain(state, faction, amount, source, opts) do
    cond do
      not Reputation.tracked?(faction) ->
        {state,
         [
           {:log, :warning,
            "[Reputation] #{state.name}: faction #{faction} is not tracked by the client (#{inspect(source)}); ignored"}
         ], []}

      faction == state.character[:faction_id] ->
        {state, [{:log, :debug, "[Reputation] #{state.name}: base faction #{faction} ignored"}],
         []}

      true ->
        opts = Keyword.put(opts, :from, starting_amount(state, faction))
        {amounts, change} = Reputation.apply_delta(state.reputation, faction, amount, opts)
        apply_reputation_change(%{state | reputation: amounts}, change, source)
    end
  end

  # What the character counts from with a faction it has no amount with.
  defp starting_amount(state, faction),
    do: Reputation.starting_amount(faction, state.character[:faction_id])

  defp apply_reputation_change(state, nil, _source), do: {state, [], []}

  defp apply_reputation_change(state, change, source) do
    effects = [
      {:save_reputation, change.faction_id, change.new},
      {:zone_reputation, change.faction_id, change.new},
      {:send, %ServerReputationUpdate{faction_id: change.faction_id, value: change.delta}},
      # (kill reputation arrives with every kill: debug; quests and admin changes: info)
      {:log, if(source_kind(source) == :kill, do: :debug, else: :info),
       "[Reputation] #{state.name} #{signed(change.delta)} with #{Reputation.name(change.faction_id)} " <>
         "(#{change.faction_id}) -> #{round(change.new)} #{Reputation.level_name(change.new_level)} (#{inspect(source)})"},
      {:telemetry, [:bezgelor, :reputation, :changed], %{delta: change.delta},
       %{
         character_id: state.character_id,
         faction_id: change.faction_id,
         source: source_kind(source)
       }}
    ]

    {state, effects, [{:reputation_level, change.faction_id, change.new_level}]}
  end

  defp signed(delta) when delta >= 0, do: "+#{round(delta)}"
  defp signed(delta), do: "#{round(delta)}"

  defp source_kind(source) when is_tuple(source), do: elem(source, 0)
  defp source_kind(source), do: source

  # ---------------------------------------------------------------------------
  # Events as achievement probes: {kind, object_id, alt, amount}
  # ---------------------------------------------------------------------------

  @doc false
  @spec probes(tuple()) :: [Achievements.probe()]
  def probes({:kill, creature_id, faction, _place}), do: probes({:kill, creature_id, faction})

  def probes({:kill, creature_id, _faction}) do
    [{:kill_creature, creature_id, 0, 1}] ++
      for group <- Targets.groups(creature_id), do: {:kill_group, group, 0, 1}
  end

  def probes({:quest_complete, quest_id}), do: [{:quest, quest_id, 0, 1}, {:quest_any, 0, 0, 1}]
  def probes({:guild_joined, type}), do: [{:guild_joined, type, 0, 1}]
  def probes({:level, level}), do: [{:level, 0, 0, level}]
  def probes({:public_event, event_id, tier}), do: [{:public_event, event_id, tier, 1}]

  def probes({:challenge, challenge_id, _tiers, first_gold?}),
    do:
      [{:challenge, challenge_id, 0, 1}] ++
        if(first_gold?, do: [{:challenge_gold, 0, 0, 1}], else: [])

  def probes({:reward_track_finished, rewards, _world}), do: [{:reward_track, rewards, 0, 1}]
  def probes({:zone_entered, zone_ids, _world}), do: for(id <- zone_ids, do: {:zone, id, 0, 1})
  def probes({:path_mission_completed, _path}), do: [{:path_mission, 0, 0, 1}]

  def probes({:path_mission_completed, _path, type}),
    do: [{:path_mission, 0, 0, 1}, {:path_mission_type, type, 0, 1}]

  def probes({:path_level, path, level}), do: [{:path_level, path, 0, level}]
  def probes({:currency, type, amount}) when amount > 0, do: [{:currency, type, 0, amount}]
  def probes({:account_currency, type, collected}), do: [{:account_currency, type, 0, collected}]
  def probes({:taxi_node, node_id}), do: [{:taxi, node_id, 0, 1}]
  def probes({:group_joined}), do: [{:group_joined, 0, 0, 1}]
  def probes({:emote, creature_id, emote_id}), do: [{:emote, creature_id, emote_id, 1}]
  def probes({:reputation_level, faction, level}), do: [{:reputation, faction, level, 1}]
  def probes({:title_count, count}), do: [{:title_count, 0, 0, count}]

  # an object used (a lockbox, a datacube, a journal): objectId = its Creature2 id, or a TargetGroup that holds it
  def probes({:activate, creature_id, _idx, _mode}),
    do:
      [{:interact, creature_id, 0, 1}] ++
        for(group <- Targets.groups(creature_id), do: {:use_group, group, 0, 1})

  # the whole zone map revealed: objectId = MapZone id
  def probes({:map_complete, map_zone_id}), do: [{:map_complete, map_zone_id, 0, 1}]

  # tradeskills: items crafted, counted by their own id (objectId = Item2) and under every objective
  # prerequisite (item type) they meet (35)
  def probes({:craft, item_id, count}),
    do: [{:craft_item, item_id, 0, count} | item_matches(:craft_match, item_id, count)]

  # (a plug's kit is also the plug collected, type 140)
  def probes({:item_acquired, item_id}),
    do: [{:item_acquired, item_id, 0, 1}] ++ for(plug <- Housing.kit_plugs(item_id), do: {:plug_kit, plug, 0, 1})

  # a multi-kill (`Zone.KillChains`): objectId = CombatReward id (4 Double Kill, 5 Triple Kill, ...)
  def probes({:combat_reward, id}), do: [{:combat_reward, id, 0, 1}]
  # an item used up (ItemConsume, type 80): objectId = Item2
  def probes({:item_consumed, item_id}), do: [{:item_consume, item_id, 0, 1}]
  # a spell the player cast, once a cast (Zone.Instance sends it for the spells an achievement counts): objectId = Spell4
  def probes({:spell_cast, spell4_id}), do: [{:spell_cast, spell4_id, 0, 1}]
  # plugs the owner has placed, and how many different ones in all: a house also counts by its size (HousingPlotType),
  # and a plug that was placed was collected
  def probes({:housing_plugs, plug_ids, different}) do
    [{:housing_plugs, 0, 0, different}] ++
      for(id <- plug_ids, %{housingPlotTypeId: type} <- [Housing.plug(id)], do: {:house_type, type, 0, 1}) ++
      for(id <- plug_ids, do: {:plug_kit, id, 0, 1})
  end

  def probes({:housing_neighbour}), do: [{:housing_neighbour, 0, 0, 1}]
  def probes({:housing_visitors, count}), do: [{:housing_visitors, 0, 0, count}]
  def probes({:housing_decor_bought, count}), do: [{:housing_decor_bought, 0, 0, count}]
  # an achievement completed counts for the achievements that list it (type 7)
  def probes({:achievement_completed, id}), do: [{:achievement, id, 0, 1}]
  def probes({:tradeskill_tier, tier_id}), do: [{:tradeskill_tier, tier_id, 0, 1}]

  # every tier up to the one reached (learning is tier 1); a repeat refresh is a no-op, since a
  # completed achievement takes no more progress
  def probes({:tradeskill_tiers, tiers}) do
    for {tradeskill_id, reached} <- tiers,
        tier <- BezgelorData.Tradeskills.tiers(tradeskill_id),
        tier.tier >= 1 and tier.tier <= reached,
        do: {:tradeskill_tier, tier.id, 0, 1}
  end

  def probes({:schematic_learned, schematic_id}), do: [{:schematic_learned, schematic_id, 0, 1}]

  # an item salvaged: counted by its own id (77) and under every objective
  # prerequisite (item family, category, level) it meets (33)
  def probes({:salvage, item_id, count}),
    do: [{:salvage, item_id, 0, count} | item_matches(:salvage_match, item_id, count)]

  def probes(_event), do: []

  defp item_matches(kind, item_id, count) do
    case BezgelorData.Store.get(:items, item_id) do
      {:ok, item} ->
        for id <- BezgelorData.AchievementIndex.object_ids(kind),
            Prerequisite.met?(id, %{item: item}),
            do: {kind, id, 0, count}

      _ ->
        []
    end
  end

  # The unit Prerequisite.tbl entries are checked against: every player field a
  # clause reads, from the character facts the engine tracks and its own
  # achievements and titles (the guild leader's facts for a guild achievement).
  defp meets_fun(state) do
    character = state.character

    unit =
      Unit.player_facts(character, %{
        achievements: MapSet.new(Achievements.completed_ids(state.achievements)),
        titles: MapSet.new(Titles.owned_ids(state.titles))
      })

    fn prerequisite_id -> Prerequisite.met?(prerequisite_id, unit) end
  end

  defp put_character(state, key, value), do: put_in(state.character[key], value)

  # ---------------------------------------------------------------------------
  # Commands (GM chat and the admin portal)
  # ---------------------------------------------------------------------------

  @doc """
  Run a command: returns the new state, a result and the effects.

    * `{:grant_achievement, id}` / `{:revoke_achievement, id}` /
      `{:set_achievement_progress, id, data0}`
    * `{:grant_title, id}` / `{:revoke_title, id}` / `{:set_active_title, id}`
    * `{:add_reputation, faction, delta}` / `{:set_reputation, faction, amount}` /
      `{:reset_reputation, faction}`
    * `{:grant_all_titles}` / `{:revoke_all_titles}`
    * the lore commands of `BezgelorWorld.Lore.Events` (datacubes, the archive,
      the zone map, tutorials)
  """
  @lore_commands [
    :grant_datacube,
    :revoke_datacube,
    :unlock_archive_entry,
    :revoke_archive_article,
    :view_archive_article,
    :reveal_map,
    :hide_map,
    :send_tutorial,
    :reset_tutorials
  ]

  @spec command(t(), tuple(), DateTime.t()) :: {t(), :ok | {:error, term()}, [tuple()]}
  def command(state, command, now)
      when is_tuple(command) and elem(command, 0) in @lore_commands do
    {state, result, effects, follow_ups} = LoreEvents.command(state, command, now)
    {state, effects} = settle(state, follow_ups, now, effects)
    {state, result, effects}
  end

  # An event of a character that is not in the world (`Progress.count/2`).
  def command(state, {:count, event}, now) do
    {state, effects} = handle(state, event, now)
    {state, :ok, effects}
  end

  def command(state, {:grant_achievement, id}, now) do
    case Achievements.grant(state.achievements, id, now) do
      {_, {:error, reason}} ->
        {state, {:error, reason}, []}

      {achievements, change} ->
        {state, effects, follow_ups} = achieved(%{state | achievements: achievements}, [change])
        {state, effects} = settle(state, follow_ups, now, effects)
        {state, :ok, effects}
    end
  end

  def command(state, {:revoke_achievement, id}, _now) do
    case Achievements.revoke(state.achievements, id) do
      {_, false} ->
        {state, {:error, :not_found}, []}

      {achievements, true} ->
        entry = %{achievement_id: id, data0: 0, data1: 0, date_completed: nil}

        {%{state | achievements: achievements}, :ok,
         [
           {:delete_achievement, id},
           {:send, %ServerAchievementUpdate{deleted: true, achievements: [entry]}},
           {:log, :info, "[Achievement] #{state.name}: achievement #{id} revoked"}
         ]}
    end
  end

  def command(state, {:set_achievement_progress, id, data0}, now) do
    case Achievements.set_progress(state.achievements, id, data0, now) do
      {_, {:error, reason}} ->
        {state, {:error, reason}, []}

      {achievements, change} ->
        {state, effects, follow_ups} = achieved(%{state | achievements: achievements}, [change])
        {state, effects} = settle(state, follow_ups, now, effects)
        {state, :ok, effects}
    end
  end

  def command(state, {:grant_title, title_id}, now) do
    if Titles.exists?(title_id) do
      {state, effects, follow_ups} = grant_title(state, title_id)
      {state, effects} = settle(state, follow_ups, now, effects)
      {state, :ok, effects}
    else
      {state, {:error, :unknown_title}, []}
    end
  end

  def command(state, {:revoke_title, title_id}, now) do
    case Titles.revoke(state.titles, title_id) do
      {_, {:error, reason}} ->
        {state, {:error, reason}, []}

      {titles, changes} ->
        state = %{state | titles: titles}

        effects =
          [
            {:save_titles, Enum.filter(Titles.rows(titles), &(&1.title_id == title_id))},
            {:send, %ServerTitleUpdate{title_id: title_id, revoked: true}},
            {:log, :info, "[Title] #{state.name} lost title #{title_id}"},
            {:telemetry, [:bezgelor, :title, :revoked], %{count: 1},
             %{character_id: state.character_id, title_id: title_id}}
          ] ++ active_title_cleared(state, changes)

        {state, effects} =
          settle(state, [{:title_count, Titles.owned_count(titles)}], now, effects)

        {state, :ok, effects}
    end
  end

  def command(state, {:set_active_title, title_id}, _now) do
    case Titles.set_active(state.titles, title_id) do
      {_, {:error, reason}} ->
        {state, {:error, reason},
         [{:log, :warning, "[Title] #{state.name}: cannot use title #{title_id}: #{reason}"}]}

      {_, :unchanged} ->
        {state, :ok, []}

      {titles, :ok} ->
        state = %{state | titles: titles}

        {state, :ok,
         [
           {:save_active_title, title_id},
           {:zone_title, title_id},
           {:log, :info, "[Title] #{state.name} set active title #{title_id}"},
           {:telemetry, [:bezgelor, :title, :set], %{count: 1},
            %{character_id: state.character_id, title_id: title_id}}
         ]}
    end
  end

  def command(state, {:grant_all_titles}, now) do
    # "client crashes if too many single title updates are sent" (NexusForever):
    # the titles are added without a packet each and the list is sent whole.
    ids =
      BezgelorData.Store.list_character_titles()
      |> Enum.map(& &1.id)
      |> Enum.filter(&(&1 <= @max_title))

    titles =
      Enum.reduce(ids, state.titles, fn id, titles -> elem(Titles.add(titles, id), 0) end)

    state = %{state | titles: titles}

    {state, effects} =
      settle(state, [{:title_count, Titles.owned_count(titles)}], now, [
        {:save_titles, Titles.rows(titles)},
        {:send, titles_packet(titles)}
      ])

    {state, :ok, effects}
  end

  def command(state, {:revoke_all_titles}, now) do
    {titles, _} =
      Enum.reduce(Titles.owned_ids(state.titles), {state.titles, []}, fn id, {titles, acc} ->
        case Titles.revoke(titles, id) do
          {titles, changes} when is_list(changes) -> {titles, acc ++ changes}
          {titles, _} -> {titles, acc}
        end
      end)

    state = %{state | titles: titles}

    effects = [
      {:save_titles, Titles.rows(titles)},
      {:send, titles_packet(titles)},
      {:save_active_title, titles.active},
      {:zone_title, titles.active}
    ]

    {state, effects} = settle(state, [{:title_count, 0}], now, effects)
    {state, :ok, effects}
  end

  # A gain like any other: it stops at the gain cap, and is refused when the character is there.
  def command(state, {:add_reputation, faction, delta}, now) do
    if delta > 0 and Map.get(state.reputation, faction, 0.0) >= Reputation.gain_cap(),
      do: {state, {:error, :reputation_cap}, []},
      else: change_reputation(state, faction, delta, [], now)
  end

  # An explicit setting: any amount within the stored bounds, above the gain cap too.
  def command(state, {:set_reputation, faction, amount}, now) do
    held = Map.get(state.reputation, faction) || starting_amount(state, faction)
    delta = Reputation.clamp(amount) - held
    change_reputation(state, faction, delta, [uncapped: true], now)
  end

  def command(state, {:reset_reputation, faction}, _now) do
    case Map.pop(state.reputation, faction) do
      {nil, _} ->
        {state, {:error, :not_found}, []}

      {old, amounts} ->
        # The client holds a running total, so undo it with a delta.
        effects = [
          {:delete_reputation, faction},
          {:send,
           %ServerReputationUpdate{
             faction_id: faction,
             value: starting_amount(state, faction) - old
           }},
          {:log, :info, "[Reputation] #{state.name}: reputation with #{faction} reset"}
        ]

        {%{state | reputation: amounts}, :ok, effects}
    end
  end

  defp change_reputation(state, faction, delta, opts, now) do
    {state, effects, follow_ups} = reputation_gain(state, faction, delta, :admin, opts)
    {state, effects} = settle(state, follow_ups, now, effects)
    {state, reputation_result(effects, faction), effects}
  end

  defp reputation_result(effects, faction) do
    if Enum.any?(effects, &match?({:save_reputation, ^faction, _}, &1)),
      do: :ok,
      else: if(Reputation.tracked?(faction), do: :ok, else: {:error, :untracked_faction})
  end

  defp active_title_cleared(state, changes) do
    if {:active, 0} in changes do
      [
        {:save_active_title, 0},
        {:zone_title, 0},
        {:log, :info, "[Title] #{state.name}: active title cleared"}
      ]
    else
      []
    end
  end

  # Handle the events a command set off.
  defp settle(state, follow_ups, now, effects) do
    {state, more} = run(state, follow_ups, now, [])
    {state, effects ++ more}
  end

  @doc "ServerTitles for the whole list (login, bulk grants)."
  @spec titles_packet(Titles.t()) :: struct()
  def titles_packet(titles) do
    %BezgelorProtocol.Packets.World.ServerTitles{
      titles:
        for(t <- Titles.rows(titles), do: Map.take(t, [:title_id, :revoked, :time_remaining]))
    }
  end

  @doc "The active title as a ServerTitleSet for the player `guid`."
  @spec title_set_packet(non_neg_integer(), non_neg_integer()) :: struct()
  def title_set_packet(guid, title_id), do: %ServerTitleSet{guid: guid, title: title_id}

  @doc "Elapsed play seconds: timed titles count down. Returns `{state, effects}`."
  @spec tick(t(), non_neg_integer(), DateTime.t()) :: {t(), [tuple()]}
  def tick(state, seconds, now) do
    case Titles.tick(state.titles, seconds) do
      {titles, []} ->
        {%{state | titles: titles},
         [{:save_titles, Enum.filter(Titles.rows(titles), &(&1.time_remaining > 0))}]}

      {titles, changes} ->
        state = %{state | titles: titles}

        expired = for {:revoked, id} <- changes, do: id

        effects =
          [{:save_titles, Titles.rows(titles)}] ++
            for(id <- expired, do: {:send, %ServerTitleUpdate{title_id: id, revoked: true}}) ++
            active_title_cleared(state, changes) ++
            [{:log, :info, "[Title] #{state.name}: timed titles expired: #{inspect(expired)}"}]

        {state, more} = settle(state, [{:title_count, Titles.owned_count(titles)}], now, effects)
        {state, more}
    end
  end
end
