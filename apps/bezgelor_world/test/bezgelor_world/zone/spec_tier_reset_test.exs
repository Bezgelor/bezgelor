defmodule BezgelorWorld.Zone.SpecTierResetTest do
  @moduledoc """
  Removing a tiered ability from an action set in a zone (#506): the client's builder resets
  the ability to tier 1 as it takes it off the bar (its remove button, a drag off the bar,
  Clear All) and sends that reset with the save. The save goes through for the set it names,
  the points come back, the client is told the new bar and tier, and the other set is left
  as it was.
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.Packets.World.ClientRequestActionSetChanges
  alias BezgelorWorld.Ability.{Loadout, Persistence}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  # Warrior abilities (Spell4Base ids): Relentless Strikes, Rampage, Kick
  @relentless 18309
  @rampage 37968
  @kick 38017
  @guid EntityId.player(9_011)
  @id 9_011

  setup do
    Application.put_env(:bezgelor_world, :ability_store, :memory)
    Persistence.reset(@id)
    world_id = 961_000 + System.unique_integer([:positive])
    {:ok, pid} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})

    on_exit(fn ->
      InstanceSupervisor.stop_instance(world_id, 1)
      Persistence.reset(@id)
    end)

    {:ok, zone: {world_id, 1}, pid: pid}
  end

  # A fake connection reporting every packet sent to it as {:sent, opcode, data}.
  defp connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
          _ -> :ok
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp enter(zone, class \\ 1) do
    player = %Entity{
      guid: @guid,
      type: :player,
      name: "Tiers",
      level: 15,
      position: {1000.0, 10.0, 1000.0},
      rotation: {0.0, 0.0, 0.0},
      health: 1000,
      max_health: 1000
    }

    character = %{id: @id, name: "Tiers", race: 1, sex: 0, class: class, level: 15, faction_id: 167}
    :ok = Instance.enter(zone, player, character, connection())
  end

  defp save(zone, spec, actions, tiers) do
    Instance.spec_request(
      zone,
      @guid,
      {:changes,
       %ClientRequestActionSetChanges{action_set_index: spec, actions: actions, action_tiers: tiers, amps: []}}
    )

    # (a cast: the zone has done it, and sent its packets, when it answers this. `sent/0` waits for a pause between
    # packets only, and the first save of a fresh VM took longer than that.)
    _ = Instance.info(zone)
    :ok
  end

  defp spec(pid), do: :sys.get_state(pid).player_info[@guid].spec

  defp sent do
    receive do
      {:sent, opcode, data} -> [{opcode, data} | sent()]
    after
      50 -> []
    end
  end

  # ServerActionSet: spec index 3 bits, unlocked 2 bits, result 6 bits (LSB first).
  defp action_set_header(data) do
    reader = BezgelorProtocol.PacketReader.new(data)
    {:ok, spec, reader} = BezgelorProtocol.PacketReader.read_bits(reader, 3)
    {:ok, _unlocked, reader} = BezgelorProtocol.PacketReader.read_bits(reader, 2)
    {:ok, result, _reader} = BezgelorProtocol.PacketReader.read_bits(reader, 6)
    {spec, result}
  end

  # ServerSpellUpdate: base 18 bits, tier 4, set index 3, activated 1.
  defp spell_update(data) do
    reader = BezgelorProtocol.PacketReader.new(data)
    {:ok, base, reader} = BezgelorProtocol.PacketReader.read_bits(reader, 18)
    {:ok, tier, reader} = BezgelorProtocol.PacketReader.read_bits(reader, 4)
    {:ok, spec, _reader} = BezgelorProtocol.PacketReader.read_bits(reader, 3)
    {base, tier, spec}
  end

  test "a bot's tier goes to the client for the summon and for the ability its button becomes", %{
    zone: zone
  } do
    enter(zone, 2)
    _ = sent()

    # Artillerybot (27002) and its Barrage (34051): the client keeps a book tier for each.
    save(zone, 0, [27_002], [{27_002, 2}])
    updates = for({:server_spell_update, d} <- sent(), do: spell_update(d))
    assert {27_002, 2, 0} in updates
    assert {34_051, 2, 0} in updates
  end

  test "on set 2, removing a tiered ability (and Clear All) saves, refunds and leaves set 1 alone",
       %{zone: zone, pid: pid} do
    enter(zone)
    tiered = [{@relentless, 3}, {@kick, 2}, {@rampage, 2}]
    save(zone, 0, [@relentless, @kick, @rampage], tiered)
    save(zone, 1, [@relentless, @kick, @rampage], tiered)
    set1 = Loadout.set(spec(pid), 0)
    assert set1.tiers == %{@relentless => 3, @kick => 2, @rampage => 2}
    _ = sent()

    # Set 2: Relentless Strikes taken off by its remove button (the reset comes with it).
    save(zone, 1, [0, @kick, @rampage], [{@relentless, 1}])
    packets = sent()

    assert [{1, 1}] = for({:server_action_set, d} <- packets, do: action_set_header(d))
    assert {@relentless, 1, 1} in for({:server_spell_update, d} <- packets, do: spell_update(d))
    assert Loadout.set(spec(pid), 1).slots == %{1 => @kick, 2 => @rampage}
    assert Loadout.set(spec(pid), 1).tiers == %{@kick => 2, @rampage => 2}
    assert Loadout.available_tier_points(spec(pid), 1, 15) == 4

    # Then Clear All on set 2.
    save(zone, 1, List.duplicate(0, 12), [{@kick, 1}, {@rampage, 1}])
    packets = sent()
    assert [{1, 1}] = for({:server_action_set, d} <- packets, do: action_set_header(d))
    assert Loadout.set(spec(pid), 1).slots == %{}
    assert Loadout.set(spec(pid), 1).tiers == %{}
    assert Loadout.available_tier_points(spec(pid), 1, 15) == 6

    # Set 1 is as it was, saved too.
    assert Loadout.set(spec(pid), 0) == set1
    assert Loadout.set(Persistence.load(%{id: @id, class: 1, level: 15}), 0).slots == set1.slots
  end
end
