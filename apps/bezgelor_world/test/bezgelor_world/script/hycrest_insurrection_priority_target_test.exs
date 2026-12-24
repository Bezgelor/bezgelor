defmodule BezgelorWorld.Script.HycrestInsurrectionPriorityTargetTest do
  @moduledoc """
  The end of Priority Target (event 433), the Hycrest Insurrection's finale in the church: Arsenax Severus speaks, his two Vanguards
  attack, and once both are down he fights. One of them has the client's faction "Friendly To All" in his own row: he could not be
  fought, so Arsenax never turned on the group and the adventure did not end. The deaths here are a player's own casts, under the rule
  that says whom a player may hurt; `damage/4` would ask nobody.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.Telegraph
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.HycrestInsurrection, as: Adventure
  alias BezgelorWorld.Scripts.HycrestInsurrection.Stage
  alias BezgelorWorld.Spell.{Caster, Unit}
  alias BezgelorWorld.Zone.CreatureCombat

  @moduletag timeout: 180_000

  # Where the group gathers before it goes in (780 counts who stands there), and where Arsenax speaks.
  @rally 45_894
  @church 45_046
  @guards [17_932, 52_719]
  @arsenax 17_928
  @sturdy 1_000_000_000
  # The Medic's Discharge (Spell4Base 38201): a channelled cone, three pulses.
  @discharge 38_201

  setup do
    fights =
      for id <- [@arsenax | @guards],
          {module, args} <- Registry.lookup(:creature, id),
          do: {:creature, [id], module, args}

    zone =
      start_zone(
        scripts:
          [
            {:map, :all, Adventure, nil},
            {:map, :all, BezgelorWorld.MallRunStations.Steps, nil}
          ] ++ fights,
        instance: %{kind: :adventure, owner: nil, difficulty: 0, defeated: []}
      )

    assert eventually(fn -> public_events(zone)[418] end, 3_000)

    medic =
      enter(zone, connection(),
        position: Stage.anchor(@rally),
        character: %{level: 15, class: 4}
      )

    :ok = Instance.update_entity(zone, medic, &%{&1 | health: @sturdy, max_health: @sturdy})

    # the adventure runs, with this stage as its last, and Arsenax is speaking
    activity(zone, {:stop, 418, :success})
    assert eventually(fn -> running?(zone, 419) end, 4_000)
    hold_timers(zone, script(zone, "HycrestInsurrection").id)
    Instance.scripts(zone, {:signal_maps, "stage", %{event: 433, stage_no: 5}})
    assert eventually(fn -> status_of(zone, 1969) == :active end, 3_000)

    # (step by step, as a group plays it: the next advance only once its step is open)
    for {objective, n, next} <- [{1969, 3, 780}, {780, 1, 195}, {195, 1, 2177}] do
      activity(zone, {:advance, 433, objective, n})

      assert eventually(fn -> status_of(zone, next) == :active end, 3_000),
             "#{objective} is done, and #{next} does not open: #{inspect(script_errors(zone), limit: 2)}"
    end

    assert eventually(fn -> live(zone, @arsenax) != [] end, 3_000), "no Arsenax"
    :ok = Instance.update_entity(zone, medic, &%{&1 | position: Stage.anchor(@church)})

    %{zone: zone, medic: medic}
  end

  defp running?(zone, id), do: match?(%{status: :active}, public_events(zone)[id])

  defp objective(zone, id),
    do: Enum.find(public_events(zone)[433].objective_states, &(&1.id == id))

  defp status_of(zone, id), do: running?(zone, 433) && objective(zone, id).status

  defp live(zone, ids) do
    for id <- List.wrap(ids),
        c <- creatures_of(zone, id, Stage.anchor(@church), 500.0),
        c.ai.state != :dead,
        do: c
  end

  # His speech has its 21 s; here it is over at once.
  defp speech_over(zone) do
    trigger(zone, "Steps", :on_signal, [:succeed, {433, 2177}])

    assert eventually(fn -> length(live(zone, @guards)) == 2 end, 3_000),
           "no guards: #{inspect(script_errors(zone), limit: 2)}"

    assert status_of(zone, 196) == :active
  end

  # May an Exile hurt this unit? (what every spell of a player asks)
  defp may_hurt?(creature),
    do:
      Caster.damageable?(Unit.target_fields(creature), %{
        type: :player,
        faction: 167,
        reputation: %{}
      })

  # The Medic goes up to it and fires at it once.
  defp shoot(zone, medic, creature) do
    {x, y, z} =
      at = CreatureCombat.current_position(creature, System.monotonic_time(:millisecond))

    from = {x, y, z + 4.0}

    :ok =
      Instance.update_entity(
        zone,
        medic,
        &%{&1 | position: from, rotation: {Telegraph.angle_to(from, at), 0.0, 0.0}}
      )

    Instance.cast_spell(zone, medic, %{
      spell4_base_id: @discharge,
      target_id: creature.entity.guid,
      client_cast_id: System.unique_integer([:positive])
    })
  end

  # The casts of `player` that started and went off (ServerSpellStart, ServerSpellGo) in the next `ms`.
  defp shots(player, ms) do
    packets = collect_packets_for(ms)

    for {:server_spell_start, start} <- packets,
        {cast, ^player} <- [cast_and_caster(start)],
        Enum.any?(packets, &match?({:server_spell_go, <<^cast::little-32, _::binary>>}, &1)),
        do: cast
  end

  defp cast_and_caster(start) do
    {:ok, cast, reader} = PacketReader.read_uint32(PacketReader.new(start))
    {:ok, _spell, reader} = PacketReader.read_bits(reader, 18)
    {:ok, _root, reader} = PacketReader.read_bits(reader, 18)
    {:ok, _parent, reader} = PacketReader.read_bits(reader, 18)
    {:ok, caster, _} = PacketReader.read_uint32(reader)
    {cast, caster}
  end

  # The Medic goes up to it and fires at it until it is dead. It has one point of health left: how long a fight takes is not the question.
  defp kill(zone, medic, creature_id, tries \\ 6) do
    case live(zone, creature_id) do
      [] ->
        :ok

      [c] when tries > 0 ->
        :ok =
          Instance.update_creature(
            zone,
            c.entity.guid,
            &put_in(&1.entity.health, min(&1.entity.health, 1))
          )

        shoot(zone, medic, c)
        eventually(fn -> live(zone, creature_id) == [] end, 2_500)
        kill(zone, medic, creature_id, tries - 1)

      _ ->
        flunk("#{creature_id} does not die of a player's shots")
    end
  end

  defp arsenax(zone), do: zone |> live(@arsenax) |> hd()

  defp stands_by?(zone), do: Map.get(arsenax(zone).script_flags, :invulnerable, false)

  # He only watches: a shot that goes off takes no health from him. `may_hurt?` is not asked, for it knows nothing of a script's
  # `invulnerable`: in the game too such a unit may be shot at, and the damage is dropped.
  defp assert_stands_by(zone, medic, tries \\ 4) do
    assert stands_by?(zone), "he can be fought already"
    %{entity: %{health: health}} = boss = arsenax(zone)
    # (what is still to come of shots fired before)
    collect_packets_for(100)
    shoot(zone, medic, boss)

    # (the last shot, or the pause after it, may still keep the Medic busy: then once more)
    cond do
      shots(medic, 1_500) != [] ->
        assert arsenax(zone).entity.health == health, "a shot hurts him"
        assert stands_by?(zone), "a shot brings him into the fight"

      tries > 1 ->
        assert_stands_by(zone, medic, tries - 1)

      true ->
        flunk("the Medic's shot at him never goes off")
    end
  end

  test "nobody can be fought while Arsenax speaks, and then a player may hurt both of his guards",
       %{zone: zone, medic: medic} do
    assert live(zone, @guards) == [], "the guards come with the end of his speech"
    assert_stands_by(zone, medic)
    speech_over(zone)

    for c <- live(zone, @guards),
        do:
          assert(
            may_hurt?(c),
            "a player cannot hurt #{c.entity.creature_id} (faction #{c.entity.faction}), and Arsenax waits for his death"
          )

    # (he watches his guards)
    assert_stands_by(zone, medic)
  end

  # Either may fall first, and the other a good while later: the first one's body is gone by then.
  for {first, second} <- [{17_932, 52_719}, {52_719, 17_932}] do
    test "shot one after the other, #{first} first: with the second Arsenax fights, and his death ends the adventure",
         %{zone: {world, instance} = zone, medic: medic} do
      speech_over(zone)
      [%{entity: %{guid: body}}] = live(zone, unquote(first))
      kill(zone, medic, unquote(first))
      send(GenServer.whereis(Instance.via_tuple(world, instance)), {:despawn_corpse, body})
      # (long enough for a mistaken turn to show)
      Process.sleep(1_500)
      assert objective(zone, 196).count == 0
      # (one guard is left)
      assert_stands_by(zone, medic)

      kill(zone, medic, unquote(second))
      assert eventually(fn -> objective(zone, 196).count == 2 end, 3_000)

      assert eventually(fn -> not stands_by?(zone) and may_hurt?(arsenax(zone)) end, 3_000),
             "nobody can fight Arsenax"

      kill(zone, medic, @arsenax)

      assert eventually(fn -> not running?(zone, 433) end, 5_000),
             "he is dead, and the stage goes on"

      assert public_events(zone)[433].status == :success
      assert_action(zone, {:match, :finish, :success})
      assert script_errors(zone) == []
    end
  end
end
