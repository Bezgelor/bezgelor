defmodule BezgelorWorld.Zone.CreaturesIndexTest do
  @moduledoc """
  The spatial index behind `Zone.Creatures.in_range/5` answers as a full scan does (the same struct with
  the index turned off, `grid: nil`) after every way a creature's stored state changes. Each writer below
  goes through its public function, and each query is made where the creature now stands and at the ends
  of its legs. The last test fails if code writes the creature map anywhere but `Zone.Creatures`.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.{AI, Entity, Spline}
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, Pets}

  @world 1
  @owner 0x2000_0001
  # Artillerybot (Exile), as in pets_test.exs.
  @artillerybot_summon 42814
  @artillerybot 59846
  # Snowstalker, the hostile creature of creature_activity_test.exs.
  @snowstalker 11441

  defp t0, do: System.monotonic_time(:millisecond)

  # The creatures found, as {guid, position}, sorted (the index does not promise an order).
  defp found(creatures),
    do: creatures |> Enum.map(&{&1.entity.guid, &1.entity.position}) |> Enum.sort()

  defp indexed(cs, position, range, dead?, now),
    do: cs |> Creatures.in_range_index(position, range, dead?, now) |> found()

  defp walked(cs, position, range, dead?, now),
    do: cs |> Creatures.in_range_walk(position, range, dead?, now) |> found()

  # Every query, from each creature's current position and from `extra_points`, gives the walk's answer,
  # and the index is exactly what a rebuild from the creature map gives.
  defp assert_index(cs, now, extra_points \\ []) do
    own = for c <- Creatures.list(cs), do: CreatureCombat.current_position(c, now)

    for position <- Enum.uniq(own ++ extra_points),
        range <- [0.5, 6.0, 40.0, 95.0],
        dead? <- [false, true] do
      assert indexed(cs, position, range, dead?, now) == walked(cs, position, range, dead?, now),
             "index and walk differ at #{inspect(position)}, range #{range}, include_dead #{dead?}"
    end

    # The living units of some creatures alone (`in_range_of/5`): the walk's, of those creatures.
    ids = cs |> Creatures.units_by_creature() |> Map.keys() |> Enum.sort() |> Enum.take(2)

    for position <- Enum.uniq(own ++ extra_points), range <- [0.5, 40.0, 95.0] do
      walk = Creatures.in_range_walk(cs, position, range, false, now)

      assert cs |> Creatures.in_range_of(ids, position, range, now) |> found() ==
               walk |> Enum.filter(&(&1.entity.creature_id in ids)) |> found()
    end

    assert Creatures.index_consistent?(cs),
           "the index is not what a rebuild from the creature map gives"
  end

  # Thirty creatures around (5000, 5000), in a few camps.
  defp block do
    Enum.reduce(1..30, {Creatures.new(@world), []}, fn i, {cs, guids} ->
      position = {5000.0 + rem(i * 37, 300) - 150.0, 0.0, 5000.0 + rem(i * 53, 300) - 150.0}
      {{:ok, guid}, cs} = Creatures.spawn(cs, rem(i, 3) + 1, position)
      {cs, [guid | guids]}
    end)
  end

  describe "every writer keeps the index equal to a scan" do
    test "spawns" do
      {cs, _guids} = block()
      assert_index(cs, t0(), [{5000.0, 0.0, 5000.0}, {4850.0, 0.0, 4850.0}])
    end

    test "a damage kill, the corpse, its despawn and the respawn" do
      now = t0()
      {cs, [guid | _]} = block()
      {{:ok, :killed, _}, cs} = Creatures.damage(cs, guid, 0, 10_000_000, now)
      assert_index(cs, now)

      cs = Creatures.despawn_corpse(cs, guid)
      assert_index(cs, now)

      cs = Creatures.respawn(cs, guid)
      assert_index(cs, now)
    end

    test "removal" do
      {cs, [a, b | _]} = block()
      cs = cs |> Creatures.remove(a) |> Creatures.remove(b)
      assert_index(cs, t0())
    end

    test "a forced move (knockback, a script's teleport)" do
      now = t0()
      {cs, [guid | _]} = block()
      target = {5090.0, 0.0, 5040.0}
      cs = Creatures.forced_move(cs, guid, target, now)
      assert_index(cs, now, [target])
    end

    test "a wander leg, while it is under way" do
      now = t0()
      {cs, [guid | _]} = block()
      start = Creatures.get(cs, guid, now).entity.position
      finish = {elem(start, 0) + 60.0, 0.0, elem(start, 2) - 45.0}

      cs =
        Creatures.update(cs, guid, fn c ->
          %{
            c
            | ai: AI.start_wander(c.ai, [start, finish], 20_000, now - 5_000),
              entity: %{c.entity | position: finish}
          }
        end)

      assert_index(cs, now, [start, finish])
    end

    test "a combat move leg (chase, leash and forced moves set one), and its end" do
      now = t0()
      {cs, [guid | _]} = block()
      start = Creatures.get(cs, guid, now).entity.position
      finish = {elem(start, 0) - 30.0, 0.0, elem(start, 2) + 30.0}

      cs =
        Creatures.update(cs, guid, fn c ->
          Map.put(c, :move, %{
            from: start,
            to: finish,
            started_at: now - 200,
            arrives_at: now + 800
          })
        end)

      assert_index(cs, now, [start, finish])
      later = now + 2_000
      assert_index(cs, later, [finish])

      cs = Creatures.update(cs, guid, &Map.put(&1, :move, nil))
      assert_index(cs, later, [finish])
    end

    test "a position set directly (a lift or platform moves its unit)" do
      now = t0()
      {cs, [guid | _]} = block()
      destination = {4700.0, 12.0, 5300.0}

      cs =
        Creatures.update(cs, guid, fn c -> %{c | entity: %{c.entity | position: destination}} end)

      assert_index(cs, now, [destination])
    end

    test "a patrol spline, which every query checks" do
      now = t0()
      {cs, [guid | _]} = block()

      nodes =
        for d <- [0.0, 10.0, 20.0, 30.0],
            do: %{position: {5000.0 + d, 0.0, 5000.0}, delay: 0.0, frame_time: 0.0}

      {:ok, spline} = Spline.new(1, nodes, 1, 0, 8.0)
      ai = AI.new({5000.0, 0.0, 5000.0}, patrol_spline: spline, patrol_spline_elapsed: 0.0)

      cs =
        Creatures.update(cs, guid, fn c ->
          %{c | ai: %{ai | state: :patrol, movement_start_time: now - 1_000}}
        end)

      assert_index(cs, now, [{5010.0, 0.0, 5000.0}])
    end

    test "a hostile creature wakes, chases a player away and goes home" do
      now = t0()
      {cs, _guid} = hostile(Creatures.new(@world), {5000.0, 0.0, 5000.0})

      {cs, _} = Creatures.tick(cs, %{77 => player({5008.0, 0.0, 5000.0})}, now, idle: true)
      assert_index(cs, now)

      Enum.reduce(1..40, cs, fn n, cs ->
        at = now + n * 250

        {cs, _} =
          Creatures.tick(cs, %{77 => player({5000.0 + 6.0 * n, 0.0, 5000.0 - 4.0 * n})}, at,
            idle: true
          )

        assert_index(cs, at)
        cs
      end)
    end

    test "a pet that follows its owner is filed where it now stands" do
      now = t0()

      state = %{
        zone_creatures: Creatures.new(@world),
        creature_casters: %{},
        entities: %{
          @owner => %Entity{
            guid: @owner,
            type: :player,
            position: {100.0, 0.0, 100.0},
            rotation: {0.0, 0.0, 0.0},
            level: 20
          }
        },
        player_info: %{@owner => %{connection: self(), character: %{faction_id: 166}, pets: %{}}}
      }

      spec = %{
        effect: %{dataBits00: @artillerybot, durationTime: 0},
        spell4_id: @artillerybot_summon
      }

      state = Pets.summon(state, @owner, spec)
      assert map_size(state.player_info[@owner].pets) == 1

      # The owner walks off; the bot follows beside them.
      state = put_in(state.entities[@owner].position, {160.0, 0.0, 100.0})

      state =
        Enum.reduce(0..40, state, fn n, state -> elem(Pets.tick(state, now + n * 250), 0) end)

      at = now + 40 * 250

      for {guid, _} <- state.player_info[@owner].pets do
        c = state.zone_creatures.creatures[guid]
        assert_index(state.zone_creatures, at, [CreatureCombat.current_position(c, at)])
      end
    end
  end

  describe "cell edges" do
    test "a creature exactly on a cell edge, at exactly the range, is found" do
      now = t0()

      {cs, _} =
        Enum.reduce(-3..3, {Creatures.new(@world), []}, fn k, {cs, acc} ->
          {{:ok, g}, cs} = Creatures.spawn(cs, 1, {5000.0 + k * 40.0, 0.0, 5000.0 + k * 40.0})
          {cs, [g | acc]}
        end)

      for k <- -3..3,
          eps <- [-1.0e-9, 0.0, 1.0e-9],
          range <- [40.0, 80.0, 120.0],
          side <- [-1, 1] do
        probe = {5000.0 + k * 40.0 + eps + side * range, 0.0, 5000.0}

        assert indexed(cs, probe, range, true, now) == walked(cs, probe, range, true, now),
               "edge #{k} eps #{eps} range #{range} side #{side}"
      end
    end
  end

  describe "the creature map has one writer" do
    test "no code outside Zone.Creatures writes it" do
      lib = Path.expand("../../../lib", __DIR__)

      writes =
        lib
        |> Path.join("**/*.ex")
        |> Path.wildcard()
        |> Enum.reject(&String.ends_with?(&1, "/zone/creatures.ex"))
        |> Enum.flat_map(fn file ->
          file
          |> File.read!()
          |> String.split("\n")
          |> Enum.with_index(1)
          |> Enum.filter(fn {line, _} -> writes_creatures?(line) end)
          |> Enum.map(fn {line, n} ->
            "#{Path.relative_to(file, lib)}:#{n}: #{String.trim(line)}"
          end)
        end)

      assert writes == [],
             "the creature map is written outside Zone.Creatures:\n" <> Enum.join(writes, "\n")
    end

    test "a function's head is no write, its body on the same line is one" do
      refute writes_creatures?("  defp took_part(%Creatures{creatures: creatures}, ai) do")
      refute writes_creatures?("  def count(%Creatures{creatures: creatures}), do: map_size(creatures)")
      assert writes_creatures?("  def clear(state), do: %Creatures{state | creatures: %{}}")
      assert writes_creatures?("    %Creatures{creatures: %{}}")
      assert writes_creatures?("    %{cs | creatures: creatures}")
    end
  end

  # A line that updates a `creatures` map: a map update, a struct literal, or a Map/put_in call on it. The head of a
  # function only reads what it matches; what follows its `do:` on the same line counts.
  defp writes_creatures?(line) do
    line = String.replace(line, ~r/^\s*defp?\s.*?(\bdo:|$)/, "")

    Regex.match?(
      ~r/\|\s*creatures:|\bcreatures:\s*Map\.(put|delete|pop|update|drop|replace|merge|put_new)|%Creatures\{[^}]*\bcreatures:|Map\.(put|delete|pop|update|drop|replace|merge|put_new)!?\(\s*[\w.()]*\.creatures\b|(put|update)_in\([^)]*\.creatures\b/,
      line
    )
  end

  defp hostile(cs, position) do
    {{:ok, guid}, cs} = Creatures.spawn(cs, 2, position)

    cs =
      Creatures.update(cs, guid, fn c ->
        c
        |> put_in([Access.key(:entity), Access.key(:creature_id)], @snowstalker)
        |> Map.put(:spawn_def, %{faction1: 171, faction2: 171, entity_type: 0})
      end)

    {cs, guid}
  end

  defp player(position),
    do: %{
      position: position,
      hit_radius: 1.0,
      faction: 166,
      alive?: true,
      level: 3,
      connection: nil,
      stealthed?: false
    }
end
