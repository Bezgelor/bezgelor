defmodule BezgelorWorld.Combat.GeistCastTest do
  @moduledoc """
  A creature's cast at an Esper's Geist finishes where it was aimed when the Geist is gone
  (docs/design/designed-values.md, Combat: creatures).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorCore.Telegraph
  alias BezgelorWorld.Zone.Instance

  @moduletag :capture_log

  @pos {1000.0, 10.0, 1000.0}
  @geist_t8 55_895
  # Eyebeams: a channel of 10 s, a pulse every second from 2 s on, in a circle of 10 m where its target stood. Its
  # damage row asks nothing of whom it strikes (Phase Blast's ask for a player, or a creature that counts as fighting).
  @eyebeams 50_317
  @health 100_000_000

  test "a pulse kills the Geist: the pulses still to come strike the player who stands there" do
    {zone, world_id} = start_zone()
    esper = enter(zone, 1, 3)
    other = enter(zone, 2, 1)
    foe = foe(world_id, zone)
    {:ok, :damaged, _} = Instance.damage_creature(zone, foe, esper, 100_000)
    {:ok, :damaged, _} = Instance.damage_creature(zone, foe, other, 10)
    watch(foe)

    Instance.cast_spell(zone, esper, %{spell4_id: @geist_t8, target_id: esper, user_initiated: false})
    [geist] = eventually(fn -> match?([_], pets(zone, esper)) && pets(zone, esper) end, 3_000, "no Geist")
    eventually(fn -> creature(zone, foe).ai.target_guid == geist end, 3_000, "the creature does not turn to the Geist")

    # One hit from death, and it deflects none (33, 101).
    :ok =
      Instance.update_creature(zone, geist, fn c ->
        %{c | entity: Map.put(%{c.entity | health: 1}, :properties, %{33 => 0.0, 101 => 0.0})}
      end)

    at = creature(zone, geist).entity.position
    move(zone, other, at)
    request = %{spell4_id: @eyebeams, target_id: geist, target_position: at, user_initiated: false}
    send(GenServer.whereis(Instance.via_tuple(world_id, 1)), {:creature_delayed_cast, foe, request})

    hit = pulse()
    assert geist in hit and other in hit
    eventually(fn -> creature(zone, geist) == nil end, 2_000, "the pulse does not kill the Geist")
    flush()
    before = player(zone, other).health
    for _ <- 1..3, do: assert(other in pulse())
    eventually(fn -> player(zone, other).health < before end, 3_000, "the pulses do no damage")
  end

  # With @health, so that no pulse kills them; an entry sets it from the class, level and gear.
  defp enter(zone, id, class) do
    guid = enter_player(zone, id, class: class, position: @pos, level: 50, report: false)
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: @health, max_health: @health})
    guid
  end

  # 15 m in front of the players and looking at them: it stands and swings at nobody.
  defp foe(world_id, zone) do
    at = ahead(@pos, 0.0, 15.0)
    guid = spawn_creature(world_id, at, level: 50, health: 1_000_000_000)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        c
        |> put_in([:entity, Access.key(:rotation)], {Telegraph.angle_to(at, @pos), 0.0, 0.0})
        |> Map.merge(%{
          auto_attack: false,
          casting_until: System.monotonic_time(:millisecond) + 60_000
        })
      end)

    guid
  end

  defp pets(zone, owner), do: zone_state(zone).player_info[owner] |> Map.get(:pets, %{}) |> Map.keys()

  defp pulse do
    assert_receive {:creature_spell, @eyebeams, hit}, 5_000
    hit
  end

  defp flush do
    receive do
      {:creature_spell, _, _} -> flush()
    after
      0 -> :ok
    end
  end

  defp watch(foe) do
    name = {__MODULE__, foe, self()}
    :ok = :telemetry.attach(name, [:bezgelor, :script, :creature_spell], &__MODULE__.told/4, {self(), foe})
    on_exit(fn -> :telemetry.detach(name) end)
  end

  def told(_event, _, %{caster: foe} = told, {test, foe}), do: send(test, {:creature_spell, told.spell4_id, told.hit})
  def told(_event, _measurements, _metadata, _config), do: :ok
end

defmodule BezgelorWorld.Script.GeistShockwaveTest do
  @moduledoc "Experiment X-89's Shattering Shockwave breaks its platform when the Geist it was aimed at goes while the bar runs."
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [cast: 4]

  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.GeneticArchives.ExperimentX89
  alias BezgelorWorld.Zone.Pets

  @moduletag :capture_log

  @world 1462
  @x89 49_198
  @x89_at {-1147.05, -111.38, -520.53}
  @sturdy 100_000_000

  for how <- [:killed, :over] do
    test "the Geist is #{how} while the bar runs: the platform still breaks" do
      zone = raid_zone()
      via = Instance.via_tuple(elem(zone, 0), elem(zone, 1))
      {ax, ay, az} = @x89_at
      esper = join(zone, {ax + 10.0, ay, az})
      [%{entity: %{guid: x89}} | _] = eventually(fn -> x89s(zone) != [] && x89s(zone) end, 3_000)
      script = Enum.find(script_list(zone), &(&1.module == ExperimentX89 and &1.owner == x89)).id
      lost = fn -> elem(Instance.scripts(zone, {:state, script}), 1).lost end
      hold_timers(zone, script)
      {:ok, :damaged, _} = damage(zone, x89, esper, 200_000)
      :ok = cast(zone, esper, {:spell4, 55_895}, 0)
      geist = eventually(fn -> :sys.get_state(via).player_info[esper] |> Map.get(:pets, %{}) |> Map.keys() |> List.first() end, 3_000)
      assert geist, "no Geist"
      assert eventually(fn -> Instance.get_creature(zone, x89).ai.target_guid == geist end, 3_000), "he does not turn to the Geist"

      %{position: at} = Instance.get_creature(zone, geist).entity
      yaw = BezgelorCore.Telegraph.angle_to(Instance.get_creature(zone, x89).entity.position, at)
      :ok = Instance.update_creature(zone, x89, &put_in(&1, [:entity, Access.key(:rotation)], {yaw, 0.0, 0.0}))
      request = %{spell4_id: 47_271, target_id: geist, target_position: at, user_initiated: false}
      send(GenServer.whereis(via), {:creature_delayed_cast, x89, request})

      go_away(unquote(how), zone, via, esper, geist, x89)
      assert Instance.get_creature(zone, geist) == nil
      assert lost.() == 0
      assert eventually(fn -> lost.() == 1 end, 5_000), "no platform broke"
    end
  end

  defp go_away(:killed, zone, _via, _esper, geist, x89), do: {:ok, :killed, _} = damage(zone, geist, x89, 2 * @sturdy)
  defp go_away(:over, _zone, via, esper, _geist, _x89), do: :sys.replace_state(via, &Pets.dismiss_all(&1, esper))

  defp x89s(zone), do: creatures_of(zone, @x89, @x89_at, 30.0)

  defp join(zone, position) do
    guid = enter(zone, connection(), position: position, id: 7_711, character: [level: 50, class: 3])
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: @sturdy, max_health: @sturdy})
    guid
  end

  defp raid_zone do
    scripts =
      for b <- Registry.all(), b.type in [:creature, :map], b.type == :creature or b.id == @world,
          do: {b.type, [b.id], b.module, b.args}

    start_zone(
      world_id: @world,
      instance_id: 700_000 + System.unique_integer([:positive]),
      instance: %{kind: :raid, owner: nil, difficulty: 1, defeated: []},
      scripts: scripts
    )
  end
end
