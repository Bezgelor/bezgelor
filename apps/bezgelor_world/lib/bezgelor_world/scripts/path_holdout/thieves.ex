defmodule BezgelorWorld.Scripts.PathHoldout.Thieves do
  @moduledoc """
  The thieves of a StopTheThieves holdout (`BezgelorWorld.Path.Holdout.thieves?/1`), as the run
  (`BezgelorWorld.Scripts.PathHoldout`) has them. The functions take the run's state and give actions and the state.

  The items stand at their places from the start, each a unit that comes in with its own effect (`birth`) and that nobody
  can hurt. A thief does not fight while there is an item for him: he runs to an item (`Holdout.pick_item/3`), takes it as he reaches it (the item's unit
  goes, and he is under the plan's `carry` spell, with which the client draws it over his head), and runs to the plan's
  `exit` (of several, `exits`, to the nearest), or to where he came in, at what the `carry` spell leaves of his pace, and at
  a walk where the plan says `walks`. Dead, he leaves a new unit of it where he fell. One who gets there is gone with it.
  With every item taken or another thief's, he fights like the others. Crowd control stops him, and he goes on after it; a Snare
  slows him.

  In the status the client counts the items that stand (value 1) and the units that carry one (value 2) for its "Items
  left", of `max_auxiliary_health` (WildStar64.exe: `GetAuxiliaryHealth` 0x140683340, `GetEscapingUnits` 0x1406835d0).
  A status makes the window say "Holdout starting!", so what changes while it runs goes out unit by unit
  (ServerPathSoldierTowerDefenseUnitUpdate and ...UnitRemove).
  """

  alias BezgelorProtocol.Packets.World.{
    ServerPathSoldierTowerDefenseUnitRemove,
    ServerPathSoldierTowerDefenseUnitUpdate
  }

  alias BezgelorData.Store
  alias BezgelorWorld.CreatureProperties
  alias BezgelorWorld.Path.Holdout
  alias BezgelorWorld.Script.{Context, SpellRows}
  alias BezgelorWorld.Zone.CreatureCombat

  # How often they are looked at.
  @look_ms 250
  # How near a thief takes an item, and how near his exit he is away (m).
  @reach 1.5
  # One on its way has moved at least this much since the last look (m).
  @moved 0.3
  # The same of one who walks.
  @walked 0.1
  # How fast a thief walks whose Creature2 row names no model: `walkLand` of nine in ten rows of Creature2ModelInfo (m/s).
  @walk 3.0
  # UnitPropertyModifier, and its property MoveSpeedMultiplier.
  @unit_property_modifier 11
  @move_speed 100
  # What the client reads in a unit's value: an item in its place, one that is being carried off.
  @in_place 1
  @carried 2

  @doc "The run's part of the state: each thief's way, by unit (`item`, the unit he is after, nil once he carries one)."
  def new, do: %{}

  @doc "The items come in."
  def set_up(plan) do
    if Holdout.thieves?(plan),
      do:
        Enum.flat_map(plan.items.places, &item(plan, &1.at, &1.yaw, :item)) ++
          [{:timer, :status, 1}],
      else: []
  end

  @doc "A wave has come: its thieves set out, and the others are sent at the players (`:thieves`, once they are there)."
  def set_out(plan), do: if(Holdout.thieves?(plan), do: [{:timer, :thieves, 1}], else: [])

  @doc "The attackers who fight the players."
  def fighters(%{plan: plan, thefts: thefts}, ctx) do
    for guid <- Context.spawned(ctx, :wave),
        %{creature_id: creature} <- [Context.creature(ctx, guid)],
        creature not in plan.items.thieves or thefts[guid] == :fights,
        do: guid
  end

  @doc """
  Looks at each thief: `{actions, state, away}`, `away` those who got away with an item. Looked at again while one lives.
  """
  def look(%{plan: plan} = s, ctx) do
    alive =
      for guid <- Context.spawned(ctx, :wave),
          %{alive?: true, creature_id: creature} = view <- [Context.creature(ctx, guid)],
          creature in plan.items.thieves,
          do: view

    {actions, s, _items, away} =
      Enum.reduce(alive, {[], s, items(ctx), []}, fn thief, {actions, s, items, away} ->
        case step(s, thief, items, ctx) do
          {more, :away} ->
            {actions ++ more, forget(s, thief.guid), items, [thief.guid | away]}

          {more, theft, items} ->
            {actions ++ more, put_in(s.thefts[thief.guid], theft), items, away}
        end
      end)

    again = if alive == [], do: [], else: [{:timer, :thieves, @look_ms}]
    {actions ++ again, s, away}
  end

  @doc "A thief is dead: what he carried lies where he fell."
  def fallen(%{plan: plan} = s, %{guid: guid} = unit, ctx) do
    # (nobody carries anything in another holdout, and its state need not have the field)
    case Map.get(s, :thefts, %{}) do
      %{^guid => %{item: nil}} ->
        %{position: at} = Context.creature(ctx, guid) || unit
        # (the players are told of the new unit once it is there)
        {remove(s, guid, @carried) ++ item(plan, at, 0.0, :dropped) ++ [{:timer, :dropped, 1}],
         forget(s, guid)}

      %{^guid => _on_his_way} ->
        {[], forget(s, guid)}

      _ ->
        {[], s}
    end
  end

  @doc "The items that lie where a thief fell, to the players of the run."
  def dropped(s, ctx),
    do:
      for(
        %{guid: guid, dropped?: true} <- items(ctx),
        action <- update(s, guid, @in_place),
        do: action
      )

  @doc "Is every item gone?"
  def all_lost?(%{thefts: thefts}, ctx),
    do: items(ctx) == [] and not Enum.any?(thefts, &match?({_, %{item: nil}}, &1))

  @doc "What the status says of the items: its units, and how many there were."
  def status(%{plan: plan} = s, ctx) do
    if Holdout.thieves?(plan) do
      thefts = s.thefts
      standing = for %{guid: guid} <- items(ctx), do: %{unit_id: guid, value: @in_place}
      carried = for {guid, %{item: nil}} <- thefts, do: %{unit_id: guid, value: @carried}
      {standing ++ carried, length(plan.items.places) / 1}
    else
      {[], 0.0}
    end
  end

  @doc "The end: the items go."
  def clean_up(plan),
    do:
      if(Holdout.thieves?(plan),
        do: [{:despawn, {:spawned, :item}}, {:despawn, {:spawned, :dropped}}],
        else: []
      )

  # -- one thief --------------------------------------------------------------------

  # (first seen: he sets out)
  defp step(%{thefts: thefts} = s, %{guid: guid} = thief, items, ctx)
       when not is_map_key(thefts, guid) do
    {more, theft, items} =
      go_for_one(s, %{item: nil, from: thief.position, at: nil, pace: nil}, thief, items, ctx)

    {[{:set_flags, guid, %{passive: true, never_fights: true, shared_kill: true}} | more], theft,
     items}
  end

  defp step(%{thefts: thefts} = s, %{guid: guid} = thief, items, ctx) do
    case thefts[guid] do
      :fights ->
        {[], :fights, items}

      %{item: nil} = theft ->
        carry(s, theft, thief, items, ctx)

      %{item: item} = theft ->
        after_item(s, theft, Enum.find(items, &(&1.guid == item)), thief, items, ctx)
    end
  end

  defp carry(s, theft, thief, items, ctx) do
    exit = way_out(s.plan, theft, thief)

    if flat(thief.position, exit) <= @reach,
      do: {[{:despawn, thief.guid} | remove(s, thief.guid, @carried)], :away},
      else: go(s.plan, theft, thief, exit, items, ctx)
  end

  # (somebody else has taken it)
  defp after_item(s, theft, nil, thief, items, ctx), do: go_for_one(s, theft, thief, items, ctx)

  defp after_item(%{plan: plan} = s, theft, item, thief, items, ctx) do
    if flat(thief.position, item.position) <= @reach and
         Context.held(ctx, thief.guid) != :incapacitated do
      take =
        [{:despawn, item.guid}, {:apply_aura, thief.guid, plan.items.carry}] ++
          remove(s, item.guid, @in_place) ++ update(s, thief.guid, @carried)

      {more, theft, items} =
        go(
          plan,
          %{theft | item: nil, at: nil},
          thief,
          way_out(plan, theft, thief),
          List.delete(items, item),
          ctx
        )

      {take ++ more, theft, items}
    else
      go(plan, theft, thief, item.position, items, ctx)
    end
  end

  # (running to the nearest of several, he has it for the nearest all the way)
  defp way_out(%{items: %{exits: [_ | _] = exits}}, _theft, thief), do: Enum.min_by(exits, &flat(&1, thief.position))
  defp way_out(%{items: items}, theft, _thief), do: Map.get(items, :exit) || theft.from

  defp go_for_one(%{plan: plan, thefts: thefts}, theft, thief, items, ctx) do
    taken = for {other, %{item: item}} <- thefts, other != thief.guid, item != nil, do: item

    case Holdout.pick_item(items, thief.position, taken) do
      nil ->
        {[{:clear_flags, thief.guid, [:passive, :never_fights, :shared_kill]}], :fights, items}

      item ->
        go(plan, %{theft | item: item.guid, at: nil}, thief, item.position, items, ctx)
    end
  end

  # Sent on his way as he sets out, and again when he has stopped or his pace is another one, unless something holds him.
  defp go(plan, theft, %{guid: guid, position: here}, to, items, ctx) do
    {pace, moved} = pace(plan, theft, guid, ctx)
    stopped? = theft.at == nil or flat(theft.at, here) < moved
    free? = Context.held(ctx, guid) == nil
    sent? = free? and (stopped? or pace != theft.pace)
    move = if sent?, do: [{:move_to, guid, to, pace}], else: []
    {move, %{theft | at: here, pace: if(sent?, do: pace, else: theft.pace)}, items}
  end

  # How fast he goes, and how far he has come at least by the next look. He runs, and is as fast with an item as the carry
  # spell lets him be: half with the crystals of "Element of Surprise" (33304), all of it with the crates of "Supply Drop"
  # (40060, which has no such row). With the crystals he walks besides.
  defp pace(%{items: %{carry: carry} = items}, %{item: nil}, guid, ctx) do
    if Map.get(items, :walks, false),
      do: {walking_pace(ctx, guid) * own_speed(ctx, guid) * carry_speed(carry), @walked},
      else: {Context.running_pace(ctx, guid) * own_speed(ctx, guid) * carry_speed(carry), @moved}
  end

  defp pace(_plan, _on_his_way_in, guid, ctx),
    do: {Context.running_pace(ctx, guid) * own_speed(ctx, guid), @moved}

  defp carry_speed(spell4_id) do
    for %{dataBits00: @move_speed, dataBits02: share} <-
          SpellRows.rows(spell4_id, @unit_property_modifier),
        reduce: 1.0,
        do: (speed -> speed * SpellRows.float(share))
  end

  # His model's walk, less the strongest Snare on him (the share it leaves of his run).
  defp walking_pace(ctx, guid) do
    unit = ctx.z.zone_creatures.creatures[guid]
    free = CreatureCombat.running_pace(Map.put(unit, :auras, %{}), ctx.now)
    walk(unit.entity.creature_id) * Context.running_pace(ctx, guid) / free
  end

  defp walk(creature_id) do
    with {:ok, %{model_info_id: model}} when is_integer(model) <-
           Store.get(:creatures, creature_id) do
      Store.get_model_walk_speed(model) || @walk
    else
      _ -> @walk
    end
  end

  # What its Creature2OverrideProperties row makes of its speed (property 100, MoveSpeedMultiplier): half for the Collectors of
  # "Honey Hunters", who are slower than the others of their swarm; a Raider or a Scavenger has none.
  defp own_speed(ctx, guid) do
    %{creature_id: creature} = Context.creature(ctx, guid)
    CreatureProperties.own_value(creature, 100) || 1.0
  end

  # -- the window -------------------------------------------------------------------

  defp update(%{plan: plan} = s, unit, value) do
    most = length(plan.items.places) / 1

    packet = %ServerPathSoldierTowerDefenseUnitUpdate{
      path_soldier_event_id: plan.event,
      unit_id: unit,
      value: value,
      max_health: most
    }

    for player <- players(s), do: {:packet, player, packet}
  end

  defp remove(%{plan: plan} = s, unit, value) do
    packet = %ServerPathSoldierTowerDefenseUnitRemove{
      path_soldier_event_id: plan.event,
      unit_id: unit,
      value: value
    }

    for player <- players(s), do: {:packet, player, packet}
  end

  # (who has the holdout's window)
  defp players(s), do: MapSet.union(s.participants, s.helpers)

  # -- items ------------------------------------------------------------------------

  defp items(ctx) do
    for tag <- [:item, :dropped],
        guid <- Context.spawned(ctx, tag),
        %{position: at} <- [Context.creature(ctx, guid)],
        do: %{guid: guid, position: at, dropped?: tag == :dropped}
  end

  # (at its place as the plan has it; one that a thief drops, on the ground where he fell)
  defp item(%{items: %{creature_id: creature}}, at, yaw, tag) do
    height = if tag == :dropped, do: %{ground: true}, else: %{keep_height: true}

    [
      {:spawn, creature, at, Map.merge(%{tag: tag, yaw: yaw, birth: true}, height)},
      {:set_flags, {:spawned, tag}, %{passive: true, invulnerable: true}}
    ]
  end

  defp forget(s, guid), do: %{s | thefts: Map.delete(s.thefts, guid)}

  defp flat({x, _, z}, {a, _, b}), do: :math.sqrt((x - a) ** 2 + (z - b) ** 2)
end
