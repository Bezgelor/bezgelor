defmodule BezgelorWorld.Zone.RunHooks do
  @moduledoc """
  The zone's notes for the feed of runs (docs/design/run-feed.md): one-line hooks from `Zone.Instance`, at the
  places where health really changes, that turn the zone's state into notes
  (`Bezgelor.Runs.Notes`).

  Every hook reads one flag of the zone's process first and is done when it is missing. It is set
  as the zone loads (`zone_loaded/1`), for a dungeon or an expedition, and for a world that has
  world bosses. In such a world a note is taken only about a fight with one of them: one side is
  the boss or a creature it brought, or both are players in that fight. A player is in it from the
  first hit on or from the boss's side, or by healing somebody who is, and out of it after a
  minute without any of that.

  Nothing here waits and nothing changes the zone's state.

  ## A hit's detail

  What a hit really took is known where the zone applies it; the spell, the shield's part and the
  critical are known where it is rolled (`Spell.Caster`). `detail/2` puts them into the hit's
  `source`, which goes from one to the other anyway, and `take/1` takes them out again before
  anything else reads or keeps that map.
  """

  alias Bezgelor.Runs
  alias Bezgelor.Runs.Notes
  alias BezgelorCore.Entity
  alias BezgelorData.Instances
  alias BezgelorWorld.{Group, ReleaseInfo}
  alias BezgelorWorld.Instances.Rules
  alias BezgelorWorld.Loot.Place
  alias BezgelorWorld.Zone.Pets

  @detail :run_detail
  @members :bezgelor_runs_members

  # Designed (docs/design/designed-values.md, "The feed of runs").
  @out_after_ms 60_000
  # A player's place in a fight is written down again at most this often.
  @still_in_ms 5_000

  # The once-a-second look at health, on a tick of its own: all idle creatures act in the one with
  # remainder 0, and the paths' work comes right after it.
  @health_tick 2
  @ticks_a_second 4

  # -- whether this zone takes notes -----------------------------------------------------

  @doc "The zone has loaded: does it take notes, and about what?"
  @spec zone_loaded(map()) :: :ok
  def zone_loaded(state) do
    if Runs.configured?() do
      mode =
        case Rules.kind(state.zone_id) do
          kind when kind in [:dungeon, :expedition] ->
            {:instance, {state.zone_id, state.instance_id},
             boss_ids([Instances.for_world(state.zone_id)])}

          :open ->
            ids =
              Instances.world_bosses()
              |> Enum.filter(&(&1["world_id"] == state.zone_id))
              |> boss_ids()

            if MapSet.size(ids) > 0, do: {:bosses, {state.zone_id, state.instance_id}, ids}

          _ ->
            nil
        end

      if mode do
        Notes.watch(mode)
        Notes.follow_switch(&on?/1)
      end
    end

    :ok
  end

  defp boss_ids(docs),
    do: for(%{} = doc <- docs, id <- Place.bosses(doc), into: MapSet.new(), do: id)

  defp on?({:instance, _, _}), do: Runs.on?()
  defp on?({:bosses, _, _}), do: Runs.world_bosses?()

  # -- a hit's detail --------------------------------------------------------------------

  @doc """
  Put a landed hit `d` (`DamageCalculator.land/2`) into its `source`, for the note where it is
  applied. Only in a zone that takes notes.
  """
  @spec detail(term(), map(), boolean()) :: term()
  def detail(source, d, periodic?) when is_map(source) do
    if Notes.watching() do
      multi = Map.get(d, :multi_hit) || %{}
      both = &((Map.get(d, &1) || 0) + (Map.get(multi, &1) || 0))

      Map.put(source, @detail, {
        both.(:shield_absorb_amount),
        both.(:absorbed_amount),
        both.(:overkill_amount),
        Map.get(d, :damage_type),
        Map.get(d, :combat_result) == 1,
        periodic?,
        multi != %{}
      })
    else
      source
    end
  end

  def detail(source, _d, _periodic?), do: source

  @doc "Put a landed heal's detail into its `source`: what was too much, the critical, a tick, a Multi-Heal."
  @spec heal_detail(term(), non_neg_integer(), boolean(), boolean(), boolean()) :: term()
  def heal_detail(source, over, crit?, periodic?, multi?) when is_map(source) do
    if Notes.watching(),
      do: Map.put(source, @detail, {over, crit?, periodic?, multi?}),
      else: source
  end

  def heal_detail(source, _over, _crit?, _periodic?, _multi?), do: source

  @doc "Take the detail out of a source: `{detail or nil, the source as it was}`."
  @spec take(term()) :: {tuple() | nil, term()}
  def take(%{@detail => detail} = source), do: {detail, Map.delete(source, @detail)}
  def take(source), do: {nil, source}

  # -- what happened ---------------------------------------------------------------------

  @doc "A hit took `lost` health from `target` (a creature or a player). `from`: a unit, nil or `:falling`."
  @spec hit(
          map(),
          integer() | :falling | nil,
          integer(),
          non_neg_integer(),
          term(),
          tuple() | nil
        ) :: :ok
  def hit(state, from, target, lost, source, detail) do
    with mode when mode != nil <- Notes.watching(),
         true <- lost > 0 or detail != nil,
         from = whose(state, from),
         key when key != nil <- run_of_hit(mode, state, from, target) do
      introduce(state, mode, key, from)
      introduce(state, mode, key, target)
      Notes.add(key, {:hit, Notes.now(), from, target, lost, spell(source), detail}, :detail)
    else
      _ -> :ok
    end
  end

  @doc "An attack was deflected."
  @spec missed(map(), integer(), integer(), term()) :: :ok
  def missed(state, from, target, source) do
    with mode when mode != nil <- Notes.watching(),
         from = whose(state, from),
         key when key != nil <- run_of_hit(mode, state, from, target) do
      introduce(state, mode, key, from)
      introduce(state, mode, key, target)
      Notes.add(key, {:miss, Notes.now(), from, target, spell(source)}, :detail)
    else
      _ -> :ok
    end
  end

  @doc """
  A player's health or shield went up by so much. The heal's spell comes a moment later
  (`healed_by/4`); a heal without one (Lifesteal) stays as it is.
  """
  @spec healed(map(), integer() | nil, integer(), non_neg_integer(), non_neg_integer()) :: :ok
  def healed(_state, _from, _target, 0, 0), do: :ok

  def healed(state, from, target, health, shield) do
    with mode when mode != nil <- Notes.watching(),
         true <- is_map_key(state.player_info, target),
         from = whose(state, from),
         key when key != nil <- run_of_heal(mode, state, from, target) do
      introduce(state, mode, key, from)

      Notes.amend(
        key,
        fn
          {:heal, at, ^from, ^target, h, s, nil, nil} ->
            {:heal, at, from, target, h + health, s + shield, nil, nil}

          _ ->
            nil
        end,
        {:heal, Notes.now(), from, target, health, shield, nil, nil}
      )
    else
      _ -> :ok
    end
  end

  @doc "A heal landed: its spell and detail, for the amounts just noted, or for none when it was all too much."
  @spec healed_by(map(), integer(), integer(), term(), tuple() | nil) :: :ok
  def healed_by(state, from, target, source, detail) do
    with mode when mode != nil <- Notes.watching(),
         true <- is_map_key(state.player_info, target),
         from = whose(state, from),
         key when key != nil <- run_of_heal(mode, state, from, target) do
      introduce(state, mode, key, from)
      spell = spell(source)

      Notes.amend(
        key,
        fn
          {:heal, at, ^from, ^target, h, s, nil, nil} ->
            {:heal, at, from, target, h, s, spell, detail}

          _ ->
            nil
        end,
        if(detail != nil and elem(detail, 0) > 0,
          do: {:heal, Notes.now(), from, target, 0, 0, spell, detail}
        )
      )
    else
      _ -> :ok
    end
  end

  @doc "A cast was interrupted. `stopped`: its spell (a player's), or the casts that stopped (a creature's)."
  @spec interrupted(map(), integer() | nil, integer(), integer() | map() | list() | nil) :: :ok
  def interrupted(state, by, target, stopped) when is_integer(by) and by != target do
    with mode when mode != nil <- Notes.watching(),
         by = whose(state, by),
         key when key != nil <- run_of_hit(mode, state, by, target) do
      introduce(state, mode, key, by)
      introduce(state, mode, key, target)
      Notes.add(key, {:interrupt, Notes.now(), by, target, stopped_spell(stopped)}, :keep)
    else
      _ -> :ok
    end
  end

  def interrupted(_state, _by, _target, _stopped), do: :ok

  @doc "A player died; `by`: the unit of the last hit, nil or `:falling`."
  @spec died(map(), integer(), integer() | :falling | nil) :: :ok
  def died(state, guid, by), do: about_player(state, guid, {:death, Notes.now(), guid, by})

  @doc "A dead player is back."
  @spec alive(map(), integer()) :: :ok
  def alive(state, guid), do: about_player(state, guid, {:alive, Notes.now(), guid})

  defp about_player(state, guid, note) do
    with mode when mode != nil <- Notes.watching(),
         key when key != nil <- run_of_player(mode, state, guid) do
      Notes.add(key, note, :keep)
    else
      _ -> :ok
    end
  end

  @doc "A creature died (`:killed`) or gave up (`:yielded`), after the note of its last hit."
  @spec fell(map(), integer(), integer() | nil, :killed | :yielded) :: :ok
  def fell(state, guid, by, how) do
    with mode when mode != nil <- Notes.watching(),
         by = whose(state, by),
         key when key != nil <- run_of_hit(mode, state, by, guid) do
      introduce(state, mode, key, guid)
      Notes.add(key, {:fell, Notes.now(), guid, how}, :keep)
    else
      _ -> :ok
    end
  end

  @doc "Item stacks from a creature kill. Only a boss we saw in this run can drop recorded loot."
  @spec dropped(integer(), [map()]) :: :ok
  def dropped(owner, entries) do
    if key = loot_run(owner) do
      for %{id: id, drop: %{kind: :item, item_id: item, count: count}} <- entries do
        Notes.add(key, {:loot, Notes.now(), owner, id, item, count}, :keep)
      end
    end

    :ok
  end

  @doc "Only what was actually delivered. The run knows which stack this is, even after another pull."
  @spec awarded(map(), integer(), pos_integer()) :: :ok
  def awarded(%{owner: owner, id: id}, recipient, count) do
    if key = loot_run(owner),
      do: Notes.add(key, {:award, Notes.now(), id, recipient, count}, :keep)

    :ok
  end

  defp loot_run(owner) do
    key =
      case Notes.watching() do
        {:instance, key, _} -> key
        {:bosses, zone, _} -> Tuple.insert_at(zone, 2, owner)
        nil -> nil
      end

    if key && Notes.known?(key) && Notes.seen(key)[owner] == :boss, do: key
  end

  @doc "A player is in the zone (for a dungeon; in a world a player joins with the fight)."
  @spec entered(map(), integer()) :: :ok
  def entered(state, guid) do
    case Notes.watching() do
      {:instance, key, _ids} -> introduce_player(state, key, guid)
      _ -> :ok
    end
  end

  @doc "A player left the zone. Called while the zone still knows them."
  @spec left(map(), integer()) :: :ok
  def left(state, guid) do
    with mode when mode != nil <- Notes.watching(),
         key when key != nil <- run_of_player(mode, state, guid),
         do: leave(key, guid)

    :ok
  end

  defp leave(key, guid) do
    Process.put(@members, Map.delete(members(), guid))
    Notes.forget(key, guid)
    Notes.add(key, {:leave, Notes.now(), guid}, :keep)
  end

  @doc "Listen for instances that are completed. Every script says it with this one event, in its zone's process."
  @spec attach() :: :ok
  def attach do
    if Runs.configured?() do
      :telemetry.detach(__MODULE__)

      :telemetry.attach(
        __MODULE__,
        Bezgelor.Events.Taxonomy.fetch(:instance_completed).telemetry,
        &__MODULE__.completed/4,
        nil
      )
    end

    :ok
  end

  @doc false
  def completed(_event, _measurements, %{outcome: "success"}, _config) do
    # (once for each player in it: the run counts it once)
    case Notes.watching() do
      {:instance, key, _ids} -> Notes.add(key, {:completed, Notes.now()}, :keep)
      _ -> :ok
    end
  end

  def completed(_event, _measurements, _meta, _config), do: :ok

  # -- once a tick -----------------------------------------------------------------------

  @doc "This tick started so many microseconds late (nil: unknown)."
  @spec tick_started(integer() | nil) :: :ok
  def tick_started(late_us), do: if(Notes.watching(), do: Notes.late(late_us), else: :ok)

  @doc "The end of creature tick `n`: the health once a second, and the notes go to the runs' processes."
  @spec tick(map(), non_neg_integer()) :: :ok
  def tick(state, n) do
    # (the switch is looked at also while the zone takes no notes, or it could not go on again)
    if rem(n, @ticks_a_second) == @health_tick, do: Notes.follow_switch(&on?/1)

    case Notes.watching() do
      nil ->
        :ok

      mode ->
        over =
          if rem(n, @ticks_a_second) == @health_tick, do: once_a_second(state, mode), else: []

        Notes.hand_over(&about(state, mode, &1), &again(state, &1))
        Enum.each(over, &Notes.drop/1)
    end
  end

  # Returns the runs that nobody is in any more.
  defp once_a_second(state, mode) do
    over = if match?({:bosses, _, _}, mode), do: fights_left(state), else: []
    for key <- Notes.keys(), do: health(state, key)
    over
  end

  # In a world, a player who has had nothing to do with the boss for a minute is out of the fight,
  # and the list can go once everyone is out and the boss has no items left to pick up.
  defp fights_left(state) do
    now = Notes.now()
    for {guid, {key, at}} <- members(), now - at > @out_after_ms, do: leave(key, guid)
    going = MapSet.new(members(), fn {_guid, {key, _at}} -> key end)
    left = Enum.reject(Notes.keys(), &MapSet.member?(going, &1))

    # A roll can finish after the last participant left combat. Keep the list for the
    # pickup, without keeping the players in combat or opening a new run.
    if left == [] or map_size(state.loot.drops) == 0 do
      left
    else
      owners =
        for {_, %{owner: owner, drop: %{kind: :item}}} <- state.loot.drops,
            into: MapSet.new(),
            do: owner

      Enum.reject(left, &MapSet.member?(owners, elem(&1, 2)))
    end
  end

  # The health of the players and the bosses the run knows, in percent, when it changed; and which
  # of the bosses fight, which tells the run when one has been left or has reset.
  defp health(state, key) do
    {health, fighting} =
      Enum.reduce(Notes.seen(key), {%{}, []}, fn
        {guid, :player}, {health, fighting} ->
          case Map.get(state.entities, guid) do
            %Entity{health: h, max_health: max}
            when is_integer(h) and is_integer(max) and max > 0 ->
              {Map.put(health, guid, percent(h, max)), fighting}

            _ ->
              {health, fighting}
          end

        {guid, :boss}, {health, fighting} ->
          case Map.get(state.zone_creatures.creatures, guid) do
            %{entity: %{health: h, max_health: max}, ai: ai}
            when is_integer(h) and is_integer(max) and max > 0 ->
              {Map.put(health, guid, percent(h, max)),
               if(h > 0 and ai.state == :combat, do: [guid | fighting], else: fighting)}

            _ ->
              {health, fighting}
          end

        _other, acc ->
          acc
      end)

    now = {health, Enum.sort(fighting)}

    case Notes.swap(key, now) do
      ^now ->
        :ok

      before ->
        {old, _} = before || {%{}, []}
        changed = for {guid, percent} <- health, old[guid] != percent, do: {guid, percent}
        Notes.add(key, {:health, Notes.now(), changed, elem(now, 1)}, :keep)
    end
  end

  # (a living unit is never at 0)
  defp percent(0, _max), do: 0
  defp percent(h, max), do: h |> Kernel.*(100) |> div(max) |> max(1) |> min(100)

  # What the run's process needs to know about the run.
  defp about(state, mode, key) do
    meta = get_in(state, [:zone_data, :instance]) || %{}

    base = %{
      world_id: state.zone_id,
      instance_id: state.instance_id,
      difficulty: Map.get(meta, :difficulty) || 0,
      prime_level: Map.get(meta, :prime_level) || 0,
      kind: elem(mode, 0),
      version: version()
    }

    case key do
      {_world, _instance, boss} -> Map.put(base, :boss, creature_id(state, boss))
      _ -> Map.put(base, :leader, &__MODULE__.leader/1)
    end
  end

  # Runs are only compared within one version: the release's, or the commit's without one.
  defp version do
    case ReleaseInfo.get() do
      %{tag: "v" <> version} -> version
      %{version: version} when is_binary(version) -> version
      _ -> BezgelorCore.Build.id()
    end
  end

  @doc "Which of these characters leads their group, or nil. It reads a table, and any process may ask."
  @spec leader([integer()]) :: integer() | nil
  def leader(characters) do
    Enum.find_value(characters, fn id ->
      with %{leader: leader} <- id |> Group.Manager.group_id() |> Group.Manager.loot_settings(),
           true <- leader in characters,
           do: leader,
           else: (_ -> nil)
    end)
  end

  # Everybody the run knows, for a process that does not. First who is there at all.
  defp again(state, key) do
    seen = Notes.seen(key)

    [{:here, Notes.now(), for({guid, :player} <- seen, do: guid)}] ++
      Enum.flat_map(seen, fn
        {guid, :player} -> player_note(state, guid)
        {guid, mark} -> unit_note(state, guid, mark)
      end)
  end

  # -- which run -------------------------------------------------------------------------

  defp run_of_hit({:instance, key, _ids}, _state, _from, _target), do: key

  defp run_of_hit({:bosses, zone, ids}, state, from, target) do
    case boss_of(state, ids, target) || boss_of(state, ids, from) do
      nil ->
        nil

      boss ->
        key = Tuple.insert_at(zone, 2, boss)
        joins(state, key, from)
        joins(state, key, target)
        key
    end
  end

  # A heal counts when its target is in the fight, and brings the healer into it.
  defp run_of_heal({:instance, key, _ids}, _state, _from, _target), do: key

  defp run_of_heal(_mode, state, from, target) do
    case members() do
      %{^target => {key, _at}} ->
        joins(state, key, from)
        key

      _ ->
        nil
    end
  end

  defp run_of_player({:instance, key, _ids}, _state, _guid), do: key

  defp run_of_player(_mode, _state, guid) do
    case members() do
      %{^guid => {key, _at}} -> key
      _ -> nil
    end
  end

  defp members, do: Process.get(@members, %{})

  defp joins(state, key, guid) when is_map_key(state.player_info, guid) do
    now = Notes.now()
    members = members()

    case members do
      %{^guid => {^key, at}} when now - at < @still_in_ms ->
        :ok

      %{^guid => {^key, _at}} ->
        Process.put(@members, Map.put(members, guid, {key, now}))

      _ ->
        with %{^guid => {other, _at}} <- members, do: leave(other, guid)
        Process.put(@members, Map.put(members(), guid, {key, now}))
        introduce_player(state, key, guid)
    end
  end

  defp joins(_state, _key, _guid), do: :ok

  # The world boss whose side this unit is on: itself, or the one that brought it.
  defp boss_of(state, ids, guid) when is_integer(guid) do
    case state.zone_creatures.creatures do
      %{^guid => %{entity: %{creature_id: id}} = creature} ->
        if MapSet.member?(ids, id),
          do: guid,
          else: boss_of_owner(state, ids, Map.get(creature, :spawn_def) || %{})

      _ ->
        nil
    end
  end

  defp boss_of(_state, _ids, _guid), do: nil

  defp boss_of_owner(state, ids, spawn_def) do
    with owner when is_integer(owner) <-
           Map.get(spawn_def, :summon) || Map.get(spawn_def, :add_of),
         %{^owner => %{entity: %{creature_id: id}}} <- state.zone_creatures.creatures,
         true <- MapSet.member?(ids, id) do
      owner
    else
      _ -> nil
    end
  end

  # What a pet does is its owner's.
  defp whose(state, guid) when is_integer(guid), do: Pets.owner(state, guid) || guid
  defp whose(_state, guid), do: guid

  # -- who is who ------------------------------------------------------------------------

  defp introduce(state, _mode, key, guid) when is_map_key(state.player_info, guid),
    do: introduce_player(state, key, guid)

  defp introduce(state, mode, key, guid) when is_integer(guid) do
    mark = if MapSet.member?(elem(mode, 2), creature_id(state, guid)), do: :boss, else: :unit

    if Notes.new?(key, guid, mark),
      do: for(note <- unit_note(state, guid, mark), do: Notes.add(key, note, :keep))

    :ok
  end

  defp introduce(_state, _mode, _key, _guid), do: :ok

  defp introduce_player(state, key, guid) do
    if Notes.new?(key, guid, :player),
      do: for(note <- player_note(state, guid), do: Notes.add(key, note, :keep))

    :ok
  end

  defp player_note(state, guid) do
    case state.player_info do
      %{^guid => %{character: character}} ->
        [
          {:enter, Notes.now(), guid, Map.get(character, :id), Map.get(character, :class),
           level(state, guid)}
        ]

      _ ->
        []
    end
  end

  defp level(state, guid) do
    case Map.get(state.entities, guid) do
      %Entity{level: level} -> level
      _ -> nil
    end
  end

  defp unit_note(state, guid, mark) do
    case creature_id(state, guid) do
      nil -> []
      id -> [{:unit, Notes.now(), guid, id, mark == :boss}]
    end
  end

  defp creature_id(state, guid) do
    case state.zone_creatures.creatures do
      %{^guid => %{entity: %{creature_id: id}}} -> id
      _ -> nil
    end
  end

  defp spell(%{spell4_id: id}) when is_integer(id), do: id
  defp spell(_source), do: nil

  defp stopped_spell(id) when is_integer(id), do: id
  defp stopped_spell(%{} = stopped), do: stopped |> Map.values() |> stopped_spell()
  defp stopped_spell([%{spell4: %{id: id}} | _]), do: id
  defp stopped_spell([{_id, %{spell4: %{id: id}}} | _]), do: id
  defp stopped_spell(_), do: nil
end
