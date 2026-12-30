defmodule BezgelorWorld.Test.ExpeditionRun do
  @moduledoc """
  A run of a housing expedition (`BezgelorWorld.Housing.Expeditions`) played by real characters in its real zone: what the tests of
  the expeditions share. Each step is the player's own (walk, use, talk, kill); no objective is advanced by hand.

  (`advance/3` is for a test of a later part of a run whose earlier part another test plays.)

  The players are given a great deal of health, so that a test of the order of things does not depend on a fight's luck, and what
  they kill they kill with one blow (`Instance.damage_creature/4`).
  """
  import ExUnit.Assertions

  alias BezgelorWorld.Instances.Commands
  alias BezgelorWorld.Test.PlotPlayer
  alias BezgelorWorld.Zone.{CreatureCombat, Instance}

  @sturdy 1_000_000_000

  @doc "A run of `expedition` (one of `Expeditions.all/0`) begun by a new character of `level`: `%{key, pid, player, guid, event, players}`."
  def start(expedition, level \\ 50) do
    player = level |> PlotPlayer.new() |> PlotPlayer.log_in()
    enter(expedition, player)
  end

  @doc "The run `player` (logged in) is taken into."
  def enter(expedition, player) do
    PlotPlayer.run(player, fn state ->
      {sent, state} = Commands.run(["enter", "#{expedition.world}"], state)
      {:ok, PlotPlayer.arrive(sent, state)}
    end)

    {world, _} = key = PlotPlayer.zone(player)
    assert world == expedition.world
    of(expedition, key, player)
  end

  @doc "The run at `key` as `player` in it plays it."
  def of(expedition, key, player) do
    run = %{
      key: key,
      pid: PlotPlayer.zone_pid(key),
      player: player,
      guid: PlotPlayer.session(player).entity_guid,
      event: expedition.event
    }

    sturdy(run)
    run
  end

  def sturdy(run),
    do:
      :ok =
        Instance.update_entity(run.key, run.guid, &%{&1 | health: @sturdy, max_health: @sturdy})

  @doc "The next thing that hurts the player kills it."
  def frail(run), do: :ok = Instance.update_entity(run.key, run.guid, &%{&1 | health: 1})

  @doc "The auras of `spell` on the player end."
  def take_off(run, spell) do
    :sys.replace_state(run.pid, fn state ->
      update_in(
        state.player_info[run.guid].auras,
        &Map.reject(&1, fn {_, aura} -> aura.spell4_id == spell end)
      )
    end)

    run
  end

  @doc "The player's health as set by `sturdy/1`, and what it has now."
  def hurt?(run), do: health(run) < @sturdy
  def health(run), do: :sys.get_state(run.pid).entities[run.guid].health
  def max_health(run), do: :sys.get_state(run.pid).entities[run.guid].max_health

  # -- the event ---------------------------------------------------------------------------------------------------------------------

  def event(run), do: Instance.scripts(run.key, :public_events)[run.event]

  def objective(run, id) do
    case event(run) do
      nil -> nil
      e -> Enum.find(e.objective_states, &(&1.id == id))
    end
  end

  def status(run, id), do: (objective(run, id) || %{})[:status]

  @doc "Has the event ended with `result`?"
  def ended?(run, result \\ :success), do: match?(%{status: ^result}, event(run))

  @doc "Wait until objective `id` has `status`; its state."
  def await(run, id, status, timeout \\ 15_000) do
    until(
      fn -> status(run, id) == status end,
      timeout,
      fn ->
        "objective #{id} is #{inspect(objective(run, id))}, not #{status}; the others: " <>
          inspect(
            for(
              o <- (event(run) || %{objective_states: []}).objective_states,
              o.status != :inactive,
              do: {o.id, o.status, o[:count]}
            )
          ) <>
          "; the player at #{inspect(:sys.get_state(run.pid).entities[run.guid].position)}; script errors #{inspect(errors(run), limit: 6)}"
      end
    )

    objective(run, id)
  end

  @doc "The time of an active objective has run out."
  def out_of_time(run, id) do
    :sys.replace_state(run.pid, fn state ->
      update_in(
        state.public_events.events[run.event].objectives[id],
        &%{&1 | activated_at: &1.activated_at - &1.def.failure_ms}
      )
    end)

    run
  end

  @doc "Give an objective `n` of its count, as the GM command does."
  def advance(run, id, n \\ 1),
    do: assert(:ok = Instance.activity(run.key, {:advance, run.event, id, n}))

  @doc "Poll `fun` until it is true, or fail with what `why` says."
  def until(fun, timeout \\ 15_000, why \\ fn -> "it did not happen" end) do
    deadline = System.monotonic_time(:millisecond) + timeout
    poll(fun, deadline, why)
  end

  defp poll(fun, deadline, why) do
    cond do
      value = fun.() ->
        value

      System.monotonic_time(:millisecond) > deadline ->
        flunk(why.())

      true ->
        Process.sleep(50)
        poll(fun, deadline, why)
    end
  end

  @doc "Wait for the event's end, and for the reward bag and the renown of the player; no script failed on the way."
  def await_success(run, bag) do
    until(fn -> ended?(run) end, 15_000, fn ->
      "the event is #{inspect(event(run), limit: 40)}"
    end)

    until(fn -> items(run)[bag] == 1 end, 15_000, fn ->
      "no bag #{bag} in #{inspect(items(run))}"
    end)

    assert renown(run) == 500
    assert errors(run) == []
    run
  end

  @doc "The errors of the zone's scripts: none, at the end of a run."
  def errors(run), do: Instance.scripts(run.key, :errors)

  @doc "The scripts' last actions, oldest first."
  def log(run), do: run.key |> Instance.scripts(:log) |> Enum.reverse() |> Enum.map(& &1.action)

  # -- the world ---------------------------------------------------------------------------------------------------------------------

  @doc "The living units of Creature2 `id` (or of several), each where it is now, nearest to the player first."
  def units(run, id) do
    ids = List.wrap(id)
    state = :sys.get_state(run.pid)
    from = state.entities[run.guid].position
    now = System.monotonic_time(:millisecond)

    for(
      {_, c} <- state.zone_creatures.creatures,
      c.entity.creature_id in ids,
      c.ai.state != :dead,
      c.entity.health > 0,
      do: c
    )
    |> Enum.map(&put_in(&1.entity.position, CreatureCombat.current_position(&1, now)))
    |> Enum.sort_by(&distance(&1.entity.position, from))
  end

  def unit(run, id), do: List.first(units(run, id))

  @doc "`unit/2`, or a failure that says what the scripts did last."
  def unit!(run, id) do
    unit(run, id) ||
      flunk(
        "no unit of #{inspect(id)}; objectives #{inspect(for(o <- (event(run) || %{objective_states: []}).objective_states, do: {o.id, o.status, o[:count]}))}; the last actions " <>
          inspect(run |> log() |> Enum.reject(&match?({:timer, :tick, _}, &1)) |> Enum.take(-25),
            limit: 200
          )
      )
  end

  @doc "Wait for `count` living units of Creature2 `id`."
  def await_units(run, id, count \\ 1, timeout \\ 15_000) do
    until(fn -> length(units(run, id)) >= count end, timeout, fn ->
      "#{length(units(run, id))} units of #{inspect(id)}, not #{count}"
    end)

    units(run, id)
  end

  def distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  def go(run, %{entity: %{position: at}}), do: go(run, at)

  def go(run, {_, _, _} = position) do
    PlotPlayer.go(run.player, position)
    run
  end

  @doc "Go to a unit and use it (its activate spell runs its time)."
  def use_unit(run, %{entity: %{guid: guid}} = unit) do
    go(run, unit)
    Instance.activate_unit(run.key, run.guid, guid)
    run
  end

  @doc "Go to a unit and speak to it."
  def talk(run, %{entity: %{guid: guid}} = unit) do
    go(run, unit)
    Instance.entity_interact(run.key, run.guid, guid)
    run
  end

  @doc "Go to a unit whose use opens a window of the client's (a small game), and win it."
  def win(run, unit) do
    use_unit(run, unit)

    cast_id =
      until(
        fn ->
          pending = :sys.get_state(run.pid).player_info[run.guid].caster.pending

          Enum.find_value(pending, fn {id, cast} ->
            if match?(%{csi: :waiting}, cast), do: id
          end)
        end,
        5_000,
        fn -> "no window opened at #{inspect(unit.entity.creature_id)}" end
      )

    # (3: it has begun; 1: won)
    for answer <- [3, 1],
        do: Instance.client_side_interaction(run.key, run.guid, cast_id, answer)

    run
  end

  @doc "The player casts `spell` at unit id `target` (0: at nobody)."
  def cast(run, spell, target) do
    Instance.cast_spell(run.key, run.guid, %{
      spell4_id: spell,
      target_id: target,
      client_cast_id: System.unique_integer([:positive])
    })
  end

  @doc "The player looks at a unit or a position."
  def look_at(run, %{entity: %{position: at}}), do: look_at(run, at)

  def look_at(run, {x, _, z}) do
    {px, _, pz} = position(run)
    yaw = :math.atan2(px - x, pz - z)
    Instance.update_entity(run.key, run.guid, &%{&1 | rotation: {yaw, 0.0, 0.0}})
    run
  end

  def position(run), do: :sys.get_state(run.pid).entities[run.guid].position

  @doc "The doors of Creature2 `id`, `[%{at: position, open: boolean}]`, by x, then z."
  def doors(run, id) do
    state = :sys.get_state(run.pid)

    for(
      {_, %{entity: %{creature_id: ^id} = e} = c} <- state.zone_creatures.creatures,
      do: %{at: e.position, open: c[:door_open] == true}
    )
    |> Enum.sort_by(fn %{at: {x, _, z}} -> {x, z} end)
  end

  @doc "Kill a unit; the blow is the player's."
  def kill(run, %{entity: %{guid: guid}}),
    do: Instance.damage_creature(run.key, guid, run.guid, 100_000_000)

  @doc "Take a unit down to `share` of its health."
  def wear(run, %{entity: %{guid: guid}}, share) do
    %{entity: %{health: health, max_health: max}} = Instance.get_creature(run.key, guid)
    Instance.damage_creature(run.key, guid, run.guid, max(health - round(max * share), 0))
  end

  @doc "The share of its health a unit has left; nil when it is dead or gone."
  def health_of(run, %{entity: %{guid: guid}}) do
    case Instance.get_creature(run.key, guid) do
      %{entity: %{health: health, max_health: max}} when health > 0 -> health / max
      _ -> nil
    end
  end

  @doc "The spells that are on the player, each once."
  def auras(run, guid \\ nil) do
    info = :sys.get_state(run.pid).player_info[guid || run.guid]
    for {_, aura} <- (info && info[:auras]) || %{}, uniq: true, do: aura.spell4_id
  end

  @doc "The renown the player was given (CurrencyType 2; the tests' quest store holds it)."
  def renown(run),
    do: get_in(BezgelorWorld.Quest.MemoryStore.dump(run.player.character.id), [:currency, 2]) || 0

  @doc "The items of the player's character, `%{item id => count}`."
  def items(run) do
    run.player.character.id
    |> BezgelorDb.Inventory.get_items()
    |> Enum.group_by(& &1.item_id, & &1.quantity)
    |> Map.new(fn {id, n} -> {id, Enum.sum(n)} end)
  end
end
