defmodule BezgelorWorld.Expeditions.CreepyLightTest do
  @moduledoc """
  What the flashlight of the Creepy Cave does to what stands in it (Spell4 60727, a cone of 15 m): its damage is for the Shadow
  Peeps (prerequisite 20182), its root for the Devourer (19661). And the bot of the round, which goes on when it was stopped.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.Test.ExpeditionRun

  alias BezgelorCore.Telegraph
  alias BezgelorWorld.Housing.Expeditions
  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Test.PlugHome
  alias BezgelorWorld.Zone.{CreatureCombat, Instance}

  @moduletag timeout: 300_000

  @davon 39_215
  @flashlight 38_732
  @totem 54_610
  @bot 54_606
  @boss 38_798
  @peep 38_784
  @devourer 48_125
  @light 41_029
  @cloud 61_155

  setup do
    PlugHome.build_fast()
    {:ok, run: start(Expeditions.for_world(1895))}
  end

  defp lit_up(run, unit) do
    {x, y, z} = unit.entity.position
    at = {x + 4.0, y, z}
    yaw = Telegraph.angle_to(at, unit.entity.position)
    go(run, at)
    Instance.player_moved(run.key, run.guid, at, {yaw, 0.0, 0.0})
  end

  # The Shadow Dweller at half his health, a player with a light on at the bot, and the round begun.
  defp begin_the_round(run) do
    await(run, 1330, :active)
    [davon] = await_units(run, @davon)
    talk(run, davon)
    await(run, 1258, :active)
    use_unit(run, unit(run, @flashlight))
    await(run, 1326, :active)
    for id <- [1326, 1760], do: advance(run, id, 5)
    [boss] = await_units(run, @boss)
    go(run, boss)
    wear(run, boss, 0.45)
    [bot] = await_units(run, @bot)
    go(run, bot)
    await_units(run, @totem, 4)
  end

  test "a Corruption Totem that stands in the light keeps its health", %{run: run} do
    [totem | _] = begin_the_round(run)
    until(fn -> @light in auras(run) end)

    shares =
      for _ <- 1..8 do
        lit_up(run, totem)
        Process.sleep(500)
        health_of(run, totem)
      end

    assert @light in auras(run)
    assert Enum.uniq(shares) == [1.0]
    assert errors(run) == []
  end

  test "the bot goes on when something has stopped it on its way", %{run: run} do
    begin_the_round(run)
    start = unit!(run, @bot).entity.position
    walked = fn from -> distance(unit!(run, @bot).entity.position, from) end

    until(fn ->
      go(run, unit!(run, @bot))
      walked.(start) > 3.0
    end)

    # (as a root or a knockback stops a creature)
    %{entity: %{guid: guid}} = unit!(run, @bot)

    :sys.replace_state(run.pid, fn state ->
      update_in(
        state.zone_creatures.creatures[guid],
        &CreatureCombat.held(&1, System.monotonic_time(:millisecond))
      )
    end)

    stopped = unit!(run, @bot).entity.position

    until(
      fn ->
        go(run, unit!(run, @bot))
        walked.(stopped) > 5.0
      end,
      8_000,
      fn -> "the bot still stands #{walked.(stopped)} m from where it was stopped" end
    )

    assert errors(run) == []
  end

  test "its damage is for the peeps, its root for the Devourer" do
    unit = fn id -> %{creature_id: id, auras: []} end
    assert Prerequisite.handled?(20_832)
    assert Prerequisite.handled?(19_661)
    assert Prerequisite.met?(20_832, unit.(@peep))
    refute Prerequisite.met?(20_832, unit.(@totem))
    refute Prerequisite.met?(20_832, unit.(@devourer))
    assert Prerequisite.met?(19_661, unit.(@devourer))
    refute Prerequisite.met?(19_661, unit.(@bot))

    # In a totem's Cloud of Darkness a peep is not hurt by the light.
    clouded = %{unit.(@peep) | auras: [@cloud]}
    refute Prerequisite.met?(20_832, clouded)
  end
end
