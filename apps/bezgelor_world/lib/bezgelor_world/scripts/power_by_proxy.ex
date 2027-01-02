defmodule BezgelorWorld.Scripts.PowerByProxy do
  @moduledoc """
  Power by Proxy (world 2967, `power-by-proxy.json`) for Exiles (9086) and Dominion (9089): Drusera's safe
  place, which her portal in Thayd (Creature2 56259) and Illium (56258) leads into.

  The client's event "Revelations of Power" (512) is the chapter's list of steps. It runs once for the whole
  instance: a group shares it, and the first player with the open quest who comes in starts it. The order of
  the steps is the event's definition (`public_event_definitions.json`); this script does what each of them
  waits for, and hears each step open and close (`on_public_event_objective/5`).

  Everything follows from which steps are open (`state.steps`), and a check twice a second puts right what a
  player lacks: the power of the current step (`Powers`), the way back out of the chasm (`Chasm`). So a player
  who logs out, dies, comes back into a later step or trails behind the group has what the step needs.

    * `Glade` - Drusera's welcome, her tree, three trees and five plants grown by the player.
    * `Chasm` - the climb and the crossing over exanite pillars the player raises.
    * `Village` - the way there, Drusera's villagers, four guardians and three buildings made by the player.
    * `Gardens` - rocks, bug swarms and overgrowth cleared away, three gardens in bloom, and the celebration.
    * `Assaults` - the sky darkens, three assaults of the Entity, Drusera's farewell and the rift home.

  The quest's last step, "Learn more about Drusera" (QuestObjective 16420, 16426), is an ActivateEntity with no
  unit, whose direction leads to a place 500 m wide (WorldLocation2 48762) that the arrival stands in. Read as
  a place it would be done on arrival, so this script owns both objectives and no general rule does them: they are done
  for everybody in the instance when the last assault is won (`Assaults`).

  The map has no zone file the server could work the player's WorldZone out from
  (`BezgelorData.ZoneMap.available?/1`), so arriving counts as entering WorldZone 2894, the `data` of "Enter
  Drusera's portal" (16419, 16425), as in the Dust Stalker (`BezgelorWorld.Scripts.DustStalker`).
  """
  use BezgelorWorld.Script, map: 2967, kind: :instanced_map, objectives: [16_420, 16_426]

  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.PowerByProxy.{Assaults, Chasm, Gardens, Glade, Powers, Village}

  @quests [9086, 9089]
  @event 512
  @enter_zone 17
  @zone 2894
  @check_ms 500

  @typedoc """
  `steps`: each event objective's status as last heard. `grown`: the plants a cast has taken. `casts`, `gifts`:
  when a player last cast at the pillars, and was last given a power. `pillars`: the raised ones. `village`,
  `gardens`, `assaults`: what those parts keep (`Village.new/0`, `Gardens.new/0`, `Assaults.new/0`).
  """
  @type state :: %{
          steps: %{non_neg_integer() => atom()},
          grown: MapSet.t(),
          casts: map(),
          gifts: map(),
          pillars: map(),
          village: map(),
          gardens: map(),
          assaults: map()
        }

  @doc "The state of a fresh instance."
  @spec new() :: state()
  def new do
    %{
      steps: %{},
      grown: MapSet.new(),
      casts: %{},
      gifts: %{},
      pillars: %{},
      village: Village.new(),
      gardens: Gardens.new(),
      assaults: Assaults.new()
    }
  end

  @doc "Is objective `id` of the event open?"
  def open?(state, id), do: state.steps[id] == :active

  @doc "Is objective `id` of the event done?"
  def done?(state, id), do: state.steps[id] == :succeeded

  @doc "Count objective `id` of the event."
  def advance(id, n \\ 1), do: {:public_event, :advance, @event, id, n}

  @doc "Unit `guid` has done its part for objective `id` and stays standing."
  def spent(id, guid), do: {:public_event, :spent, @event, {id, guid}}

  @doc "Drusera's line `text_id`, after `ms`."
  def line(text_id, ms), do: {:timer, {:line, text_id}, ms}

  @doc "Drusera's communicator message `id` to everybody, after `ms`."
  def message(id, ms), do: {:timer, {:message, id}, ms}

  @doc """
  Drusera stands at `position`, facing `yaw` (radians), and nowhere else. She is another Creature2 in each part of the
  chapter (`creature`): the glade and the chasm, the way to the village and the gardens, the square from then on.
  """
  def drusera_at(position, yaw, creature \\ nil) do
    [
      {:cancel_timer, {:chasm, :drusera_leaves}}
      | for(id <- druseras(), do: {:despawn, {:creature_id, id}})
    ] ++
      [{:spawn, creature || Glade.drusera(), position, yaw: yaw, level: 50, tag: :drusera}]
  end

  defp druseras, do: [Glade.drusera(), Village.drusera(), Gardens.drusera_of_the_square()]

  # Drusera Blast - w2967 - Flavor (2 s cast), and the unseen unit it is cast at, "Drusera Blast Target - w2967".
  @her_cast 59_226
  @her_target 53_969

  @doc "Drusera casts at `position`, for `ms`."
  def cast_at(position, ms) do
    [
      {:spawn, @her_target, position, tag: :her_target, keep_height: true},
      {:cast, {:spawned, :drusera}, @her_cast, {:spawned, :her_target}},
      {:timer, :her_target_leaves, ms}
    ]
  end

  @impl true
  def on_load(_ctx), do: {Village.load() ++ Gardens.load(), new()}

  @impl true
  def on_add_to_map(%{type: :player, guid: guid}, ctx) do
    [
      {:quest_objective, guid, @enter_zone, @zone, 1},
      {:timer, :check, @check_ms} | start(ctx, guid)
    ]
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: guid}, ctx) do
    state = Context.state(ctx)

    state = %{state | casts: Map.delete(state.casts, guid), gifts: Map.delete(state.gifts, guid)}
    {[], Assaults.left(guid, state)}
  end

  def on_remove_from_map(_entity, _ctx), do: :ok

  # (An event that runs already is left as it is: a relog, a second member. One that is over does not begin again.)
  defp start(ctx, guid) do
    accepted = QuestLog.state(:accepted)

    if not Assaults.over?(Context.state(ctx)) and
         Enum.any?(@quests, &(Context.quest_state(ctx, guid, &1) == accepted)),
      do: [{:public_event, :start, @event}],
      else: []
  end

  @impl true
  def on_public_event_objective(@event, id, status, count, ctx) do
    state = Context.state(ctx)
    state = %{state | steps: Map.put(state.steps, id, status)}
    {village, state} = Village.step(id, status, count, state)
    {gardens, state} = Gardens.step(id, status, count, state)
    {assaults, state} = Assaults.step(id, status, count, state)

    {Glade.step(id, status, count) ++ Chasm.step(id, status) ++ village ++ gardens ++ assaults,
     state}
  end

  def on_public_event_objective(_event, _id, _status, _count, _ctx), do: :ok

  # A borrowed power cast by a player (`Powers.Casts`).
  @impl true
  def on_signal(:power, cast, ctx) do
    state = Context.state(ctx)

    cond do
      cast.spell == Glade.power() -> Glade.cast(cast, state, ctx)
      cast.spell == Chasm.power() -> Chasm.cast(cast, state, ctx)
      cast.spell == Village.life() -> Village.create(cast, state, ctx)
      cast.spell == Village.building() -> Village.build(cast, state, ctx)
      cast.spell in Gardens.spells() -> Gardens.cast(cast, state, ctx)
      true -> :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  # (`exit_unit` and `portal` move the player after this: `BezgelorWorld.Zone.Instance`)
  @impl true
  def on_activate(_player, %{creature_id: id}, _kind, ctx),
    do: Assaults.used(id, Context.state(ctx))

  @impl true
  def on_timer(:check, _data, ctx) do
    case Context.players(ctx) do
      [] ->
        :ok

      players ->
        here = Enum.filter(players, &(&1.alive? and not &1.arriving?))
        state = Context.state(ctx)
        {gifts, state} = Powers.check(here, state, ctx)
        {pillars, state} = Chasm.check(here, state, ctx)
        {village, state} = Village.check(here, state, ctx)
        {gardens, state} = Gardens.check(here, state, ctx)
        {assaults, state} = Assaults.check(here, state, ctx)

        {[{:timer, :check, @check_ms} | Glade.check(here, state)] ++
           gifts ++ pillars ++ village ++ gardens ++ assaults, state}
    end
  end

  def on_timer({:line, text_id}, _data, ctx) do
    for id <- druseras(),
        Context.creatures(ctx, id) != [],
        do: {:say, {:creature_id, id}, {:line, text_id}}
  end

  def on_timer({:elder_line, text_id}, _data, _ctx),
    do: [{:say, {:creature_id, Village.elder()}, {:line, text_id}}]

  def on_timer(:her_target_leaves, _data, _ctx), do: [{:despawn, {:spawned, :her_target}}]

  def on_timer({:message, id}, _data, _ctx), do: [{:talking_head, :players, id}]
  def on_timer({:advance, id}, _data, _ctx), do: [advance(id)]
  def on_timer({:glade, what}, data, ctx), do: Glade.timer(what, data, ctx)
  def on_timer({:chasm, what}, data, ctx), do: Chasm.timer(what, data, ctx)

  def on_timer({:village, what}, data, ctx),
    do: Village.timer(what, data, ctx, Context.state(ctx))

  def on_timer({:gardens, what}, data, ctx),
    do: Gardens.timer(what, data, ctx, Context.state(ctx))

  def on_timer({:assaults, what}, data, ctx),
    do: Assaults.timer(what, data, ctx, Context.state(ctx))

  def on_timer(_name, _data, _ctx), do: :ok
end
