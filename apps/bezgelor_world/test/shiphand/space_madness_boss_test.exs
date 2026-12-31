defmodule BezgelorWorld.Shiphand.SpaceMadnessBossTest do
  @moduledoc """
  Space Madness: Exact Change 3.0 (Creature2 46483; on veteran 3.1, 69204), the last of the lab's four waves (objective
  1662), is Friendly To All (219) in the client's rows. A player's own strike must hurt it: no strike did, the wave stayed
  alive and the mission could not go past the lab. The expedition's crew, of the same faction, still cannot be hurt.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorWorld.Scripts.SpaceMadness

  @event 390
  # The Warrior's level 1 builder, Relentless Strikes (Spell4Base).
  @warrior_builder 18_309
  # The Panicked Workers of the observation deck: Friendly To All, sent by nobody.
  @workers [46_062, 46_063]

  defp zone(difficulty) do
    start_zone(
      scripts: [
        {:map, :all, SpaceMadness, nil},
        {:public_event, [@event], SpaceMadness.Event, nil}
      ],
      instance: %{kind: :expedition, owner: nil, difficulty: difficulty, defeated: []}
    )
  end

  # The creatures of the lab's waves as the instance document has them.
  defp lab_waves(row) do
    space_madness = BezgelorData.Instances.for_world(2149)
    lab = Enum.find(space_madness["shiphand"]["holdouts"], &(&1["id"] == "lab"))

    for wave <- lab["waves"] do
      for %{"creature" => c} <- wave, do: if(is_map(c), do: c[row], else: c)
    end
  end

  defp living(zone, id),
    do: zone |> creatures_of(id, {0.0, 0.0, 0.0}, 100_000.0) |> Enum.find(&(&1.ai.state != :dead))

  defp tick(zone), do: trigger(zone, "SpaceMadness", :on_timer, [{:holdout, "lab"}, nil])

  # The next wave of the lab: all of its creatures stand.
  defp await_wave(zone, ids) do
    assert eventually(
             fn ->
               tick(zone)
               Enum.all?(ids, &(alive_of(zone, &1) > 0))
             end,
             20_000
           ),
           "the wave #{inspect(ids)} did not come"
  end

  # The player strikes the creature from 2.5 m, facing it, until `done?` (given the creature) or `strikes` are made.
  defp strike(zone, player, id, done?, strikes \\ 8) do
    Enum.reduce_while(1..strikes, false, fn n, _ ->
      case living(zone, id) do
        nil ->
          {:halt, true}

        c ->
          {x, y, z} = c.entity.position
          {dx, _, dz} = BezgelorWorld.CombatCase.ahead({0.0, 0.0, 0.0}, 0.0, 2.5)
          Instance.player_moved(zone, player, {x - dx, y, z - dz}, {0.0, 0.0, 0.0})

          Instance.cast_spell(zone, player, %{
            spell4_base_id: @warrior_builder,
            target_id: c.entity.guid,
            client_cast_id: n
          })

          if eventually(fn -> done?.(Instance.get_creature(zone, c.entity.guid)) end, 1_200),
            do: {:halt, true},
            else: {:cont, false}
      end
    end)
  end

  defp hurt?(c), do: c.entity.health < c.entity.max_health

  for {mode, difficulty} <- [{"normal", 0}, {"veteran", 1}] do
    test "on #{mode}, the player's strikes hurt Exact Change 3.0 and its death clears the lab; the crew cannot be hurt" do
      zone = zone(unquote(difficulty))
      player = enter_sturdy(zone, connection(), position: wl(37_466), id: 7_701, luck: false)
      flush()
      assert eventually(fn -> event(zone, @event) end, 3_000)

      # To the observation deck and its workers.
      advance(zone, @event, 1579)
      advance(zone, @event, 1588)
      move(zone, player, wl(37_702))
      await_status(zone, @event, 1589, :active)
      assert eventually(fn -> Enum.all?(@workers, &(alive_of(zone, &1) > 0)) end, 10_000)

      for id <- @workers,
          do: refute(strike(zone, player, id, &hurt?/1, 3), "a strike hurt the worker #{id}")

      # On to the lab. The first three waves fall to the server's hand.
      advance(zone, @event, 1589)
      await_status(zone, @event, 1590, :active)
      advance(zone, @event, 1590, objective(zone, @event, 1590).required)
      await_status(zone, @event, 1591, :active)
      move(zone, player, wl(37_621))
      await_status(zone, @event, 1591, :succeeded)
      advance(zone, @event, 1592)
      await_status(zone, @event, 1656, :active)
      advance(zone, @event, 1656)
      await_status(zone, @event, 1662, :active)

      {first, [[boss | _] = last]} = unquote(mode) |> lab_waves() |> Enum.split(3)

      for wave <- first do
        await_wave(zone, wave)
        kill_all(zone, wave)
      end

      await_wave(zone, last)
      assert boss == unquote(if mode == "normal", do: 46_483, else: 69_204)
      kill_all(zone, last -- [boss])
      assert %{status: :active, count: 3} = objective(zone, @event, 1662)

      assert strike(zone, player, boss, &hurt?/1),
             "no strike took health from Exact Change 3.0 (#{boss})"

      # A level 3 Warrior would need hundreds of strikes for all of its health: the server leaves it 1, the last is the player's.
      c = living(zone, boss)
      damage(zone, c.entity.guid, player_guid(), c.entity.health - 1)
      assert %{entity: %{health: health}} = living(zone, boss)
      assert health > 0

      assert strike(zone, player, boss, &(&1.ai.state == :dead)),
             "Exact Change 3.0 did not fall to the player's strike"

      assert eventually(
               fn ->
                 tick(zone) && match?(%{status: :succeeded}, objective(zone, @event, 1662))
               end,
               5_000
             ),
             "objective 1662 is #{inspect(objective(zone, @event, 1662))} with the last wave dead"

      assert_packets_accepted()
    end
  end
end
