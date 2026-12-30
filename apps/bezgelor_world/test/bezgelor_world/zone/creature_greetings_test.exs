defmodule BezgelorWorld.Zone.CreatureGreetingsTest do
  @moduledoc """
  People notice a player who walks up to them (`BezgelorWorld.Zone.CreatureGreetings`): they turn, wave or nod, and turn back.
  Ticked on a simulated clock.
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.AI
  alias BezgelorProtocol.{CreatureMovement, PacketReader}
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Zone.{CreatureGreetings, Creatures, CreatureTalks}

  # A dweller of Woodhaven (Exile), whose people wave and nod.
  @dweller 31_138
  # Merchant Niro of Thayd, whose people wave.
  @vendor 19_825
  # A physician whose people were only recorded talking.
  @talker 28_761
  # An inmate of the Deadrock prison who waves.
  @inmate 23_101
  # A miner with a pickaxe in the hand.
  @miner 16_687
  # The players' two sides, and the faction of each side's people.
  @exile 167
  @exiles_people 171
  @dominion 166
  @dominions_people 170
  # The villagers of the Stormseekers: neutral to both sides, and a player may attack them.
  @stormseekers 1018
  # Friendly To All: neutral to a player too, but at peace.
  @friendly_to_all 219
  @home {1000.0, 0.0, 1000.0}
  @start 1_000_000
  @greetings [118, 124]

  # Somebody of kind `id` who stands `east` m east of home and looks along +x.
  defp person(cs, east \\ 0.0, id \\ @dweller) do
    {x, y, z} = @home
    at = {x + east, y, z}
    {{:ok, guid}, cs} = Creatures.spawn(cs, 1, at)

    cs =
      Creatures.update(cs, guid, fn c ->
        entity = %{
          c.entity
          | creature_id: id,
            position: at,
            faction: @exiles_people,
            rotation: {-:math.pi() / 2, 0.0, 0.0}
        }

        c
        |> Map.merge(%{
          entity: entity,
          ai: %{AI.new(at) | wander_enabled: false}
        })
        |> Map.put(:spawn_def, %{faction1: @exiles_people, faction2: @exiles_people})
      end)

    {cs, guid}
  end

  defp of_faction(cs, guid, faction) do
    Creatures.update(cs, guid, fn c ->
      %{c | entity: %{c.entity | faction: faction}}
      |> Map.put(:spawn_def, %{faction1: faction, faction2: faction})
    end)
  end

  # Does somebody of this kind and faction greet a player of `side` who walks up to them?
  defp greeted?(id, faction, side, reputation \\ %{}) do
    {cs, guid} = one(id)
    cs = of_faction(cs, guid, faction)
    pid = client([guid])
    at = &%{9_001 => Map.put(player(pid, &1, side), :reputation, reputation)}
    {cs, _} = second(cs, at.(15.0), 0)
    {_cs, got} = second(cs, at.(4.0), 1)
    Enum.any?(got, &match?({_pid, {:emote, _}}, &1))
  end

  defp one(id \\ @dweller) do
    {cs, guid} = person(Creatures.new(1), 0.0, id)
    {CreatureGreetings.mark(CreatureTalks.mark(cs)), guid}
  end

  # A client that has the creatures `guids`; it tells this process what it gets of them.
  defp client(guids) do
    test = self()
    pid = spawn_link(fn -> relay(test) end)
    for guid <- guids, do: CreatureViewers.add(guid, pid)
    on_exit(fn -> CreatureViewers.remove_all(pid) end)
    pid
  end

  defp relay(test) do
    receive do
      {:"$gen_cast", {:send_packet, :server_emote, data}} ->
        {:ok, emote, _reader} = data |> PacketReader.new() |> PacketReader.read_bits(14)
        send(test, {:got, self(), {:emote, emote}})

      {:"$gen_cast", {:send_packet, :server_entity_command, data}} ->
        send(test, {:got, self(), {:turn, timeless(data)}})

      {:"$gen_cast", {:send_packet, :server_entity_stand_state, _data}} ->
        send(test, {:got, self(), :stands})

      {:sync, from} ->
        send(from, {:synced, self()})

      _other ->
        :ok
    end

    relay(test)
  end

  # A player `metres` north of home.
  defp player(pid, metres, faction \\ @exile) do
    {x, y, z} = @home

    %{
      position: {x, y, z + metres},
      hit_radius: 1.0,
      faction: faction,
      alive?: true,
      level: 50,
      connection: pid,
      stealthed?: false
    }
  end

  # The zone's second `n` with these players: `{cs, [{client, what}]}`. (Nobody's own gestures are due.)
  defp second(cs, players, n) do
    cs =
      Enum.reduce(Map.keys(cs.creatures), cs, fn guid, cs ->
        Creatures.update(cs, guid, &Map.put(&1, :next_emote_at, @start + 10_000_000))
      end)

    {cs, _casts} = Creatures.tick(cs, players, @start + n * 1000, idle: true)

    for {_guid, %{connection: pid}} <- players do
      send(pid, {:sync, self()})
      assert_receive {:synced, ^pid}, 5_000
    end

    {cs, mail()}
  end

  defp mail do
    receive do
      {:got, pid, what} -> [{pid, what} | mail()]
    after
      0 -> []
    end
  end

  # The player `pid` at these distances, a second each from second `n` on: what it got, by the second.
  defp walk(cs, pid, metres, n \\ 0, faction \\ @exile) do
    {cs, got} =
      metres
      |> Enum.with_index(n)
      |> Enum.reduce({cs, %{}}, fn {m, n}, {cs, got} ->
        {cs, new} = second(cs, %{9_001 => player(pid, m, faction)}, n)
        {cs, if(new == [], do: got, else: Map.put(got, n, Enum.map(new, &elem(&1, 1))))}
      end)

    {cs, got}
  end

  # The packet that turns `guid` to `yaw`, without its time.
  defp facing(guid, yaw) do
    guid |> CreatureMovement.encode(CreatureMovement.face_commands({yaw, 0.0, 0.0})) |> timeless()
  end

  # A movement packet without the four bytes after the guid: the millisecond it was made in, which
  # is another one for the packet a test makes to compare with.
  defp timeless(<<guid::binary-size(4), _time::binary-size(4), rest::binary>>), do: guid <> rest

  test "somebody turns to a player who comes near, waves or nods, and turns back" do
    {cs, guid} = one()
    pid = client([guid])
    {cs, got} = walk(cs, pid, [15.0, 8.0, 4.0] ++ List.duplicate(4.0, 60))

    # The player stands to the north (+z): a unit faces atan2(dx, dz) = yaw + pi.
    assert [{:turn, turned}, {:emote, emote}] = got[2]
    assert turned == facing(guid, CreatureGreetings.yaw(@home, {1000.0, 0.0, 1004.0}))
    assert_in_delta abs(CreatureGreetings.yaw(@home, {1000.0, 0.0, 1004.0})), :math.pi(), 0.001
    assert emote in @greetings
    assert got[5] == [:stands]
    assert got[7] == [{:turn, facing(guid, -:math.pi() / 2)}]
    # Once: who stays there is not greeted again.
    assert Map.keys(got) == [2, 5, 7]
    assert cs.creatures[guid].entity.rotation == {-:math.pi() / 2, 0.0, 0.0}
  end

  test "the same person greets the same player again after ten minutes only" do
    {cs, guid} = one()
    pid = client([guid])
    {cs, %{1 => _}} = walk(cs, pid, [15.0, 4.0, 15.0])
    {cs, got} = walk(cs, pid, [15.0, 4.0, 15.0], 100)
    assert Map.take(got, [101]) == %{}
    {_cs, got} = walk(cs, pid, [15.0, 4.0, 15.0], 700)
    assert [{:turn, _}, {:emote, _}] = got[701]
  end

  test "a player who arrives beside somebody is not greeted, nor one who stays more than 5 m away" do
    {cs, guid} = one()
    pid = client([guid])
    assert {_cs, got} = walk(cs, pid, [3.0, 3.0, 4.0, 7.0, 3.0])
    assert got == %{}
    assert {_cs, got} = walk(cs, pid, [15.0, 5.5, 5.5, 15.0])
    assert got == %{}
  end

  test "a player is greeted every 20 s at most" do
    {cs, a} = person(Creatures.new(1), 0.0)
    {cs, b} = person(cs, 40.0)
    cs = CreatureGreetings.mark(cs)
    pid = client([a, b])
    {x, y, z} = @home
    at = fn east -> %{9_001 => %{player(pid, 0.0) | position: {x + east, y, z + 3.0}}} end

    {cs, []} = second(cs, at.(20.0), 0)
    {cs, [_turn, _emote]} = second(cs, at.(0.0), 1)
    {cs, _} = second(cs, at.(20.0), 10)
    {cs, []} = second(cs, at.(40.0), 11)
    {cs, []} = second(cs, at.(20.0), 20)
    {_cs, [_turn_b, _emote_b]} = second(cs, at.(40.0), 21)
  end

  test "the first of several is greeted and the others see it; in a crowd nobody greets" do
    for {others, greeted?} <- [{4, true}, {5, false}] do
      {cs, guid} = one()
      pids = [first | _] = for _ <- 0..others, do: client([guid])

      far =
        pids |> Enum.with_index() |> Map.new(fn {pid, i} -> {9_001 + i, player(pid, 20.0)} end)

      {cs, []} = second(cs, far, 0)
      near = Map.new(far, fn {id, p} -> {id, %{p | position: player(first, 4.0).position}} end)
      {cs, got} = second(cs, near, 1)

      if greeted? do
        assert Enum.sort(for {pid, {:emote, _}} <- got, do: pid) == Enum.sort(pids)
        # One greeting for all of them, and none a second later.
        assert {_cs, []} = second(cs, near, 2)
      else
        assert got == []
      end
    end
  end

  test "a player farther than 30 m, or who doesn't have the person in view, sees none of it" do
    {cs, guid} = one()
    {near, far, blind} = {client([guid]), client([guid]), client([])}

    players = %{
      9_001 => player(near, 15.0),
      9_002 => player(far, 31.0),
      9_003 => player(blind, 15.0)
    }

    {cs, []} = second(cs, players, 0)
    # The one who doesn't have it is first to come near: nobody is greeted.
    {cs, []} = second(cs, %{players | 9_003 => player(blind, 3.0)}, 1)
    {_cs, got} = second(cs, %{players | 9_001 => player(near, 3.0)}, 2)
    assert got |> Enum.map(&elem(&1, 0)) |> Enum.uniq() == [near]
  end

  test "enemies, the dead, and who is busy are not greeted" do
    {cs, guid} = one()
    pid = client([guid])
    {_cs, got} = walk(cs, pid, [15.0, 4.0, 4.0], 0, @dominion)
    refute Enum.any?(got, fn {_n, what} -> Enum.any?(what, &match?({:emote, _}, &1)) end)

    dead = %{player(pid, 4.0) | alive?: false}
    {there, []} = second(cs, %{9_001 => player(pid, 15.0)}, 0)
    assert {_cs, []} = second(there, %{9_001 => dead}, 1)

    busy = Creatures.update(cs, guid, &Map.put(&1, :casting_until, @start + 60_000))
    assert {_cs, got} = walk(busy, pid, [15.0, 4.0, 4.0])
    assert got == %{}
  end

  test "each side's people greet their own side's players and none of the other's" do
    assert greeted?(@dweller, @exiles_people, @exile), "an Exile isn't greeted by Exiles"
    refute greeted?(@dweller, @exiles_people, @dominion), "Exiles greet a Dominion player"

    assert greeted?(@dweller, @dominions_people, @dominion),
           "a Dominion player isn't greeted by the Dominion's"

    refute greeted?(@dweller, @dominions_people, @exile), "the Dominion's people greet an Exile"
  end

  test "neutral people greet a player who can't attack them, and no other" do
    for {side, own} <- [{@exile, @exiles_people}, {@dominion, @dominions_people}] do
      refute greeted?(@dweller, @stormseekers, side),
             "a neutral fighter greeted a player of #{side} who may attack it"

      assert greeted?(@dweller, @friendly_to_all, side),
             "somebody at peace with everybody didn't greet a player of #{side}"

      # The player's own standing with them counts, both ways.
      assert greeted?(@dweller, @stormseekers, side, %{@stormseekers => 8_000}),
             "friends by reputation don't greet a player of #{side}"

      refute greeted?(@dweller, own, side, %{own => -8_000}),
             "enemies by reputation greet a player of #{side}"
    end
  end

  test "one who dies meanwhile is not turned back" do
    {cs, guid} = one()
    pid = client([guid])
    {cs, %{1 => _}} = walk(cs, pid, [15.0, 4.0])
    cs = Creatures.update(cs, guid, &%{&1 | ai: AI.set_dead(&1.ai)})
    {cs, got} = walk(cs, pid, List.duplicate(4.0, 10), 2)
    back = facing(guid, -:math.pi() / 2)
    refute Enum.any?(got, fn {_n, what} -> {:turn, back} in what end)
    assert cs.greetings.turned == %{}
  end

  test "a vendor greets but doesn't turn, and whose people only talk says a word" do
    {cs, guid} = one(@vendor)
    {_cs, got} = walk(cs, client([guid]), [15.0, 4.0] ++ List.duplicate(4.0, 10))
    assert [{:emote, emote}] = got[1]
    assert emote in @greetings
    refute Enum.any?(got, fn {_n, what} -> Enum.any?(what, &match?({:turn, _}, &1)) end)

    {cs, guid} = one(@talker)
    {_cs, got} = walk(cs, client([guid]), [15.0, 4.0])
    assert {:emote, 75} in got[1]
  end

  test "who talks with somebody, walks, holds a tool, is on duty, or is locked up greets nobody" do
    {cs, _guid} = one()
    assert filed(cs) == 1
    {cs, _guid} = one(@miner)
    assert filed(cs) == 0
    {cs, _guid} = one(@inmate)
    assert filed(cs) == 0

    {cs, _a} = person(Creatures.new(1), 0.0)
    {cs, b} = person(cs, 2.0)

    # Face to face.
    cs = Creatures.update(cs, b, &put_in(&1.entity.rotation, {:math.pi() / 2, 0.0, 0.0}))
    assert cs |> CreatureTalks.mark() |> CreatureGreetings.mark() |> filed() == 0
    assert cs |> CreatureGreetings.mark() |> filed() == 2

    assert cs
           |> Creatures.update(b, &Map.put(&1, :wander, %{}))
           |> CreatureGreetings.mark()
           |> filed() == 1
  end

  # The towns' people as they are placed, by what the client's faction table says of them: so that the sides are not only ours.
  @tag timeout: 600_000
  test "in the Exiles' towns an Exile is greeted, in Illium a Dominion player, and no guard greets" do
    for {world, people, friend, foe} <- [
          {51, ["Woodhaven Dweller", "Thayd Citizen"], @exile, @dominion},
          {22, ["Illium Citizen"], @dominion, @exile}
        ] do
      {_count, cs} = Creatures.load_spawns(Creatures.new(world))
      cs = cs |> CreatureTalks.mark() |> CreatureGreetings.mark()

      greeters =
        for {_cell, guids} <- cs.greetings.people, guid <- guids, uniq: true do
          c = cs.creatures[guid]
          id = c.entity.creature_id
          {faction, _} = ServerEntityCreate.creature_factions(c)
          {BezgelorData.Names.name(:creature, id), id, faction}
        end

      refute Enum.any?(greeters, fn {name, _, _} -> name =~ ~r/guard|soldier|memorial/i end)

      for name <- people do
        kinds = for {^name, id, faction} <- greeters, do: {id, faction}
        assert kinds != [], "no #{name} greets anybody"

        for {id, faction} <- kinds do
          assert greeted?(id, faction, friend),
                 "#{name} #{id} (#{faction}) doesn't greet a friend"

          refute greeted?(id, faction, foe), "#{name} #{id} (#{faction}) greets an enemy"
        end
      end
    end
  end

  defp filed(cs), do: cs.greetings.people |> Map.values() |> List.flatten() |> length()
end
