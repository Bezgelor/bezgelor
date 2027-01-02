defmodule BezgelorWorld.PowerByProxyHelpers do
  @moduledoc """
  What the tests of "Power by Proxy" (world 2967, event 512; issue #2436) do in the real zone on the real data: a
  character with the quest comes in, walks, talks, presses the button of a borrowed power, and reads the event.

  `skip_to/2` brings the event to a later step by advancing the open ones, for a test that is about that step alone;
  the walks through every step use the player's own actions only.
  """
  import BezgelorWorld.ScriptCase
  import ExUnit.Assertions

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.PowerByProxy
  alias BezgelorWorld.Scripts.PowerByProxy.Village
  alias BezgelorWorld.Zone.Instance

  @world 2967
  @event 512
  @drusera 53_461
  @arrival 41_310
  @rift_spell 70_176
  @factions %{9086 => 167, 9089 => 166}

  @doc "A fresh instance with the chapter's scripts."
  def proxy_zone do
    casts = PowerByProxy.Powers.Casts

    start_zone(
      world_id: @world,
      instance_id: System.unique_integer([:positive]),
      instance: %{kind: :micro, difficulty: 0, owner: {:solo, 1}},
      scripts: [
        {:map, [@world], PowerByProxy, nil},
        {:spell, PowerByProxy.Powers.spells(), casts, nil}
      ]
    )
  end

  @doc "`n` character ids of this test, forgotten at its end."
  def characters(n) do
    id = 84_000 + System.unique_integer([:positive]) * 10
    ids = for k <- 0..(n - 1), do: id + k
    Enum.each(ids, &MemoryStore.reset/1)
    ExUnit.Callbacks.on_exit(fn -> Enum.each(ids, &MemoryStore.reset/1) end)
    ids
  end

  @doc "The quest as a character has it who goes through the portal."
  def hold(id, quest),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: 1,
        flags: 2,
        objectives: [1, 1, 0],
        reset: nil
      })

  @doc "The quest's objectives."
  def progress(id, quest),
    do: Enum.find_value(MemoryStore.load(id), &(&1.id == quest && &1.objectives))

  @doc "The character comes in, with the quest (`quest:`, 9086 by default) and `at:` a place, else at the arrival."
  def come_in(zone, id, opts \\ []) do
    quest = Keyword.get(opts, :quest, 9086)
    if progress(id, quest) == nil, do: hold(id, quest)

    guid =
      enter(zone, connection(),
        id: id,
        position: opts[:at] || place(@arrival),
        character: [level: 45, faction_id: @factions[quest]]
      )

    # (the zone gives a player who comes in the health of their level)
    health = opts[:health] || 1_000_000
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: health, max_health: health})
    assert eventually(fn -> event(zone) != nil end, 5_000), "event 512 did not start"
    guid
  end

  @doc "A WorldLocation2's position."
  def place(id) do
    {:ok, l} = Store.get_world_location(id)
    {l.position0 / 1, l.position1 / 1, l.position2 / 1}
  end

  def distance(a, b), do: Context.distance(a, b)

  def event(zone), do: public_events(zone)[@event]

  @doc "An objective of the event."
  def step(zone, id), do: Enum.find(event(zone).objective_states, &(&1.id == id))

  @doc "The ids of the open objectives."
  def open(zone),
    do: Enum.sort(for %{status: :active, id: id} <- event(zone).objective_states, do: id)

  @doc "Wait for exactly these objectives to be open."
  def assert_open(zone, ids, timeout \\ 5_000) do
    assert eventually(fn -> open(zone) == Enum.sort(ids) end, timeout),
           "open: #{inspect(open(zone))}, expected #{inspect(ids)}"
  end

  @doc "Bring the event to objective `id` without the steps before it."
  def skip_to(zone, id) do
    assert eventually(
             fn ->
               id in open(zone) or
                 (for(o <- open(zone), do: advance(zone, o)) && false)
             end,
             20_000
           ),
           "step #{id} did not open: #{inspect(open(zone))}"
  end

  @doc "Count an objective once."
  def advance(zone, id), do: trigger(zone, "PowerByProxy", :on_timer, [{:advance, id}, nil])

  @doc "The player goes to a place, facing `yaw`, and the zone knows."
  def go(zone, guid, position, yaw \\ nil) do
    Instance.player_moved(zone, guid, position, yaw && {yaw, 0.0, 0.0})
    _ = Instance.info(zone)
    :ok
  end

  @doc "The yaw that looks from one place to another (forward is (-sin yaw, -cos yaw))."
  def facing({x, _, z}, {tx, _, tz}), do: :math.atan2(-(tx - x), -(tz - z))

  @doc "Where the zone has the player."
  def where(zone, guid) do
    {:ok, %{position: position}} = Instance.get_entity(zone, guid)
    position
  end

  @doc "The one unit of a creature id within `range` of a place, once it is there."
  def unit(zone, creature_id, position, range \\ 12.0) do
    found =
      eventually(fn -> List.first(creatures_of(zone, creature_id, position, range)) end, 8_000)

    assert found, "no #{creature_id} near #{inspect(position)}"
    found.entity
  end

  @doc "Walk up to a unit and talk to it."
  def talk(zone, guid, creature_id, position) do
    unit = unit(zone, creature_id, position)
    {x, y, z} = unit.position
    go(zone, guid, {x + 1.5, y, z + 1.5})
    Instance.entity_interact(zone, guid, unit.guid)
  end

  @doc "Talk to Drusera, who stands at `position`."
  def talk_to_drusera(zone, guid, position), do: talk(zone, guid, @drusera, position)

  @doc "The living units of a creature id anywhere in the village and its gardens."
  def standing(zone, creature_id) do
    # (`creatures_of/4` gives the dead as well, for as long as they lie there)
    for %{ai: %{state: state}} = unit when state != :dead <-
          creatures_of(zone, creature_id, Village.centre(), 260.0),
        do: unit
  end

  @doc "Walk with Drusera from the far side of the chasm until she has been followed to the square."
  def follow_drusera(zone, guid) do
    followed = fn ->
      for %{entity: %{position: {x, y, z}}} <- standing(zone, Village.drusera()),
          do: go(zone, guid, {x + 2.0, y, z})

      step(zone, 2229).status == :succeeded
    end

    assert eventually(followed, 70_000), "she did not lead to the square"
  end

  @doc "Press the button of the floating bar, aimed `at` a point (or nowhere): `:cast` or `:none`."
  def press(zone, guid, at \\ nil, index \\ 0),
    do:
      Instance.bar_button(zone, guid, %{
        set: 7,
        index: index,
        target: 0,
        position: at,
        client_cast_id: System.unique_integer([:positive])
      })

  @doc "Use an Escape Rift (its activate spell is a yes/no window) and answer it with a yes."
  def use_rift(zone, guid, rift) do
    collect_packets_for(300)
    Instance.activate_unit(zone, guid, rift, :cast, 1)
    <<cast_id::little-32, _::binary>> = await_spell_start(@rift_spell)
    Instance.client_side_interaction(zone, guid, cast_id, 3)
    Instance.client_side_interaction(zone, guid, cast_id, 1)
  end

  @doc "Has the player the aura of a gift spell?"
  def has_power?(zone, guid, gift),
    do: Enum.any?(Instance.spell_state(zone, guid).auras, &(&1.spell4_id == gift))

  @doc "Wait for the bar of a gift spell."
  def await_power(zone, guid, gift) do
    assert eventually(fn -> has_power?(zone, guid, gift) end, 8_000), "no power #{gift}"
  end

  @doc "Wait for the bar of a gift spell to go."
  def await_no_power(zone, guid, gift) do
    assert eventually(fn -> not has_power?(zone, guid, gift) end, 5_000), "still has #{gift}"
  end

  @doc "The text ids of what was said (`{:say, _, {:line, id}}`), in order."
  def said(zone), do: for({_, {:say, _, {:line, id}}} <- actions(zone), do: id)

  @doc "The communicator messages shown, in order."
  def messages(zone), do: for({_, {:talking_head, _, id}} <- actions(zone), do: id)
end
