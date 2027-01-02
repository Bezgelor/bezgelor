defmodule BezgelorWorld.Zone.SparringRulesTest do
  @moduledoc """
  Who takes part in a staged fight (`Zone.Sparring`, off in the test configuration, GitHub #1364) and when a bout stops: on the real
  spawns, with the clock in the test's hand.
  """
  # async: false: the setting is the node's.
  use ExUnit.Case, async: false

  alias BezgelorCore.AI
  alias BezgelorData.Store
  alias BezgelorProtocol.{CreatureView, PacketWriter}
  alias BezgelorProtocol.Packets.World.{ServerEntityStandState, ServerEntityStatUpdateInteger}
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Quest.Relations
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, Sparring}

  @moduletag timeout: 300_000

  @worlds [22, 51, 426, 990, 1061]
  @yeti 51_126
  @survivors [11_172, 11_173]

  # Injured Soldier, Injured Trooper (two), Dead Corrupted Cankertail, Wounded Galehorn Steer, Protostar Crash
  # Survivor (a quest's unit, used), the Caretaker (a quest giver).
  @left_out [38_178, 40_728, 40_729, 39_197, 35_850, 18_880, 47_398]

  defp fighter?(creature_id) do
    spawn = %{
      id: 1,
      creature_id: creature_id,
      position: [0.0, 0.0, 0.0],
      rotation: [0.0, 0.0, 0.0]
    }

    Sparring.spawn_fighter(spawn) != nil
  end

  describe "who fights" do
    test "nobody hurt, and nobody a player comes to for something else" do
      assert Enum.filter(@left_out, &fighter?/1) == []
    end

    test "a name says who is past fighting, whatever else its row says" do
      # (today each fails another rule as well: no attack its model can animate, a quest, an activate spell)
      for id <- Enum.take(@left_out, 5), do: assert(Sparring.hurt?(id), "#{id} is not past fighting")
      # The Crash Survivors only cower; a Deadly Deadrock Inmate is deadly, not dead.
      for id <- [@yeti, 22_602, 37_545 | @survivors], do: refute(Sparring.hurt?(id), "#{id} is past fighting")
    end

    test "the Landing Site's scene and Whitevale's prison riot stay" do
      # Prison Guard, Deadly Deadrock Inmate (deadly, not dead).
      for id <- [@yeti, 22_602, 37_545 | @survivors],
          do: assert(fighter?(id), "#{id} no longer fights")
    end

    test "in no world does a unit with a quest or an activate spell fight" do
      for world <- @worlds do
        {:ok, %{creature_spawns: spawns}} = Store.get_creature_spawns(world)

        for id <-
              spawns
              |> Enum.filter(&Sparring.spawn_fighter/1)
              |> Enum.map(& &1.creature_id)
              |> Enum.uniq() do
          {:ok, row} = Store.get_creature_full(id)
          refute Relations.service_creature?(id), "#{id} has quests or sells"

          for n <- 0..3,
              do: assert((row[:"spell4IdActivate0#{n}"] || 0) == 0, "#{id} has an activate spell")
        end
      end
    end
  end

  describe "a bout" do
    setup do
      Application.put_env(:bezgelor_world, :sparring, true)
      on_exit(fn -> Application.put_env(:bezgelor_world, :sparring, false) end)

      {_count, cs} = Creatures.load_spawns(Creatures.new(426), [])
      cs = Sparring.mark(cs)

      yeti =
        Enum.find(
          Creatures.list(cs),
          &(&1.entity.creature_id == @yeti and Map.has_key?(&1, :spar_partner))
        )

      assert yeti, "no yeti was marked"
      me = self()

      for guid <- [yeti.entity.guid, yeti.spar_partner] do
        CreatureViewers.add(guid, me)
        on_exit(fn -> CreatureViewers.remove(guid, me) end)
      end

      players = %{1 => %{position: yeti.entity.position, connection: me}}
      {:ok, cs: cs, yeti: yeti.entity.guid, survivor: yeti.spar_partner, players: players}
    end

    test "stops while a player uses one of the two, and goes on afterwards", ctx do
      %{cs: cs, yeti: yeti, survivor: survivor} = ctx
      now = System.monotonic_time(:millisecond)

      for used <- [yeti, survivor] do
        {cs, packets} = swing_due(cs, now, ctx)
        assert casts(packets) == [{yeti, survivor}]

        {cs, packets} = cs |> Creatures.set_busy(used, true, 1) |> swing_due(now + 3_000, ctx)
        assert casts(packets) == [], "a blow while #{used} was in use"

        {_cs, packets} = cs |> Creatures.set_busy(used, false) |> swing_due(now + 5_000, ctx)
        assert casts(packets) == [{yeti, survivor}]
      end
    end

    test "stops while the partner is dead, gone, walked away or too far off", ctx do
      %{cs: cs, yeti: yeti, survivor: survivor} = ctx
      now = System.monotonic_time(:millisecond)
      {x, y, z} = Map.fetch!(cs.creatures, yeti).entity.position

      kept_from = %{
        "dead" => &%{&1 | ai: AI.set_dead(&1.ai)},
        "gone" => &Map.put(&1, :despawned, true),
        "walked away" => &Map.put(&1, :move, %{}),
        "too far off" => fn c -> %{c | entity: %{c.entity | position: {x + 9.0, y, z}}} end
      }

      for {what, change} <- kept_from do
        {going, packets} = swing_due(cs, now, ctx)
        assert casts(packets) == [{yeti, survivor}]

        {stopped, packets} = going |> Creatures.update(survivor, change) |> swing_due(now + 3_000, ctx)
        assert casts(packets) == [], "a blow at a partner that is #{what}"
        assert stances(packets, yeti) == [ServerEntityStandState.state0()], "its weapons stay out (#{what})"

        # The partner is back as it was, as after a respawn or a fight.
        back = Map.fetch!(cs.creatures, survivor)
        {_cs, packets} = stopped |> Creatures.update(survivor, fn _ -> back end) |> swing_due(now + 5_000, ctx)
        assert casts(packets) == [{yeti, survivor}]
      end
    end

    test "goes on as a player fights the partner, until that is behind it, far off or dead", ctx do
      %{cs: cs, yeti: yeti, survivor: survivor} = ctx
      now = System.monotonic_time(:millisecond)
      {x, y, z} = Map.fetch!(cs.creatures, yeti).entity.position
      {px, py, pz} = Map.fetch!(cs.creatures, survivor).entity.position
      far = 9.0 / :math.sqrt((px - x) * (px - x) + (pz - z) * (pz - z))
      at = fn c, position -> %{c | entity: %{c.entity | position: position}} end
      fight = &%{&1 | ai: AI.enter_combat(&1.ai, 1)}

      {cs, packets} = swing_due(cs, now, ctx)
      assert casts(packets) == [{yeti, survivor}]

      {on, packets} = cs |> Creatures.update(survivor, fight) |> swing_due(now + 3_000, ctx)
      assert casts(packets) == [{yeti, survivor}], "the fighter stops as its foe turns to a player"
      assert stances(packets, yeti) == [], "its weapons go away"
      assert Map.fetch!(on.creatures, yeti).ai.state == :idle

      foe = Map.fetch!(on.creatures, survivor)
      assert foe.entity.health == foe.entity.max_health

      stops = %{
        "behind it" => &at.(&1, {2 * x - px, py, 2 * z - pz}),
        "too far off" => &at.(&1, {x + far * (px - x), y, z + far * (pz - z)}),
        "dead" => &%{&1 | ai: AI.set_dead(&1.ai)}
      }

      for {what, change} <- stops do
        {_cs, packets} = on |> Creatures.update(survivor, change) |> swing_due(now + 6_000, ctx)
        assert casts(packets) == [], "a blow at a foe that is #{what}"
      end
    end

    test "who comes into view during it sees the weapons out", ctx do
      %{cs: cs, yeti: yeti} = ctx
      now = System.monotonic_time(:millisecond)
      sheathed = ServerEntityStatUpdateInteger.stat_sheathed()

      out? = fn cs ->
        packets = CreatureView.packets_for(Map.fetch!(cs.creatures, yeti))

        stances(packets, yeti) == [ServerEntityStandState.stand()] and
          Enum.any?(packets, &(&1 == stat_packet(yeti, sheathed, 0)))
      end

      refute out?.(cs)
      {cs, _} = swing_due(cs, now, ctx)
      assert out?.(cs)

      {cs, _} = cs |> Creatures.set_busy(yeti, true, 1) |> swing_due(now + 3_000, ctx)
      refute out?.(cs)
    end

    test "brings the weapons out once, and again after a real fight however short", ctx do
      %{cs: cs, yeti: yeti} = ctx
      now = System.monotonic_time(:millisecond)

      {cs, packets} = swing_due(cs, now, ctx)
      assert stances(packets, yeti) == [ServerEntityStandState.stand()]

      {cs, packets} = swing_due(cs, now + 2_000, ctx)
      assert casts(packets) != []
      assert stances(packets, yeti) == []

      # A player hits it and is gone: two seconds later it is idle again, its weapons put away.
      cs =
        Creatures.update(cs, yeti, fn c ->
          fighting = %{c | ai: AI.enter_combat(c.ai, 1)}
          %{CreatureCombat.entered_combat(fighting, c.entity.position) | ai: c.ai}
        end)

      _ = sent()
      {_cs, packets} = swing_due(cs, now + 4_000, ctx)
      assert casts(packets) != []
      assert stances(packets, yeti) == [ServerEntityStandState.stand()]
    end

    test "a hit right after a swing ends the swing at once, and only once", ctx do
      %{cs: cs, yeti: yeti} = ctx
      now = System.monotonic_time(:millisecond)

      {cs, packets} = swing_due(cs, now, ctx)
      assert casts(packets) != []
      assert finishes(packets) == []

      c = Map.fetch!(cs.creatures, yeti)
      fighting = %{c | ai: AI.enter_combat(c.ai, 1)}
      hit = CreatureCombat.entered_combat(fighting, c.entity.position)
      assert length(finishes(sent())) == 1, "the swing's end waits for the end of the fight"

      # Back at peace: the next idle tick has nothing left to end.
      cs = Creatures.update(cs, yeti, fn _ -> %{hit | ai: c.ai} end)
      {_cs, packets} = swing_due(cs, now + 4_000, ctx)
      assert casts(packets) != []
      assert finishes(packets) == []
    end
  end

  # The yeti's idle tick at `now` with its next swing due, and what the player was sent.
  defp swing_due(cs, now, %{yeti: yeti, players: players}) do
    cs = Creatures.update(cs, yeti, &Map.put(&1, :spar_next_at, now))
    cs = Sparring.tick(cs, Map.fetch!(cs.creatures, yeti), now, players)
    {cs, sent()}
  end

  defp sent do
    receive do
      {:"$gen_cast", {:send_packet, opcode, data}} -> [{opcode, data} | sent()]
    after
      0 -> []
    end
  end

  defp casts(packets) do
    for {:server_spell_start, data} <- packets,
        %{caster_id: caster, primary_target_id: target} = SpellPacketDecode.start(data),
        do: {caster, target}
  end

  defp finishes(packets), do: for({:server_spell_finish, data} <- packets, do: data)

  defp stat_packet(guid, stat, value) do
    packet = %ServerEntityStatUpdateInteger{unit_id: guid, stat: stat, value: value}
    {:ok, writer} = ServerEntityStatUpdateInteger.write(packet, PacketWriter.new())
    {:server_entity_stat_update_integer, PacketWriter.to_binary(writer)}
  end

  defp stances(packets, guid) do
    for {:server_entity_stand_state, <<^guid::little-32, _::4, state::4, _::binary>>} <- packets,
        do: state
  end
end
