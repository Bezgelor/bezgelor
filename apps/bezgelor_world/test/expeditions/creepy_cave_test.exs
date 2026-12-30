defmodule BezgelorWorld.Expeditions.CreepyCaveTest do
  @moduledoc """
  Creepy Cave (housing expedition 503, world 1895, public event 333) played from Researcher Davon to the Shadow Dweller's death by
  one character in the real zone (`BezgelorWorld.Test.ExpeditionRun`), and the parts of it that can go wrong: a fissure looked into
  without a light, the darkness with nobody at the bot, and a group that dies in it.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.Test.ExpeditionRun

  alias BezgelorWorld.Housing.Expeditions
  alias BezgelorWorld.Scripts.Expeditions.CreepyCave
  alias BezgelorWorld.Test.PlugHome
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 300_000

  @davon 39_215
  @flashlight 38_732
  @fissure 48_252
  @sites [48_241, 48_222, 48_301]
  @totem 54_610
  @bot 54_606
  @boss 38_798
  @peep 38_784

  @light 41_029
  @helmet 41_048
  @radiant 60_923

  setup do
    PlugHome.build_fast()
    {:ok, run: start(Expeditions.for_world(1895))}
  end

  defp to_the_fissures(run) do
    await(run, 1330, :active)
    [davon] = await_units(run, @davon)
    talk(run, davon)
    await(run, 1330, :succeeded)
    await(run, 1258, :active)
    use_unit(run, unit(run, @flashlight))
    await(run, 1258, :succeeded)
    await(run, 1326, :active)
    await_units(run, @fissure, 8)
    run
  end

  # (the way there is the first test's)
  defp straight_to_the_boss(run) do
    to_the_fissures(run)
    for id <- [1326, 1760], do: advance(run, id, 5)
    [boss] = await_units(run, @boss)
    boss
  end

  # Would a second player with a light on be refused the unit `guid`?
  defp refused_to_another?(run, guid) do
    %{id: id} = Enum.find(Instance.scripts(run.key, :list), &(&1.module == CreepyCave))
    {:ok, s} = Instance.scripts(run.key, {:state, id})
    CreepyCave.refuses_unit?(:another, guid, %{s | lit: MapSet.put(s.lit, :another)})
  end

  test "Davon, the flashlight, five fissures and what comes out of them: then the Shadow Dweller is there",
       %{run: run} do
    to_the_fissures(run)

    kinds =
      for n <- 1..5 do
        until(fn -> @light in auras(run) end)
        %{entity: %{guid: guid}} = fissure = unit(run, @fissure)
        use_unit(run, fissure)
        [site] = await_units(run, @sites)

        # (it stands for a moment: a second press of it is nothing, and whoever else has a light on is refused it)
        use_unit(run, fissure)
        until(fn -> refused_to_another?(run, guid) end)
        until(fn -> not Enum.any?(units(run, @fissure), &(&1.entity.guid == guid)) end)
        until(fn -> objective(run, 1326).count >= n or status(run, 1326) == :succeeded end)
        if n < 5, do: assert(objective(run, 1326).count == n)
        kill(run, site)
        until(fn -> objective(run, 1760).count >= n or status(run, 1760) == :succeeded end)
        site.entity.creature_id
      end

    # All three kinds, and the fissures that were left are gone.
    assert kinds |> Enum.uniq() |> Enum.sort() == Enum.sort(@sites)
    await(run, 1259, :active)
    await_units(run, @boss)
    until(fn -> units(run, @fissure) == [] end)
    assert errors(run) == []
  end

  test "the Shadow Dweller, his darkness and the four totems, to the end and the reward bag", %{
    run: run
  } do
    boss = straight_to_the_boss(run)
    go(run, boss)
    wear(run, boss, 0.45)
    await(run, 2355, :active)
    [bot] = await_units(run, @bot)
    assert_in_delta distance(bot.entity.position, {-7.0, 0.43, 15.0}), 0.0, 1.0

    # He cannot be hurt now.
    health = unit(run, @boss).entity.health
    kill(run, unit(run, @boss))
    assert unit(run, @boss).entity.health == health

    go(run, bot)
    await(run, 2356, :active)
    await_units(run, @totem, 4)
    until(fn -> @radiant in auras(run) end)

    # With the bot from one to the next: it waits at each until the totem is destroyed.
    for n <- 1..4 do
      until(
        fn ->
          bot = unit!(run, @bot)
          go(run, bot)
          totem = unit(run, @totem)
          distance(totem.entity.position, bot.entity.position) < 5.0
        end,
        60_000,
        fn ->
          "the bot is at #{inspect(unit(run, @bot).entity.position)}, the totems at #{inspect(Enum.map(units(run, @totem), & &1.entity.position))}"
        end
      )

      # What is in a totem's cloud is healed faster than it is hurt.
      if n == 1 do
        peep = unit(run, @peep)
        wear(run, peep, 0.3)
        until(fn -> health_of(run, peep) == 1.0 end)
        kill(run, unit(run, @totem))
        wear(run, peep, 0.3)
        Process.sleep(2_500)
        assert_in_delta health_of(run, peep), 0.3, 0.05
      else
        kill(run, unit(run, @totem))
      end

      until(fn -> objective(run, 2356).count >= n or status(run, 2356) == :succeeded end)
    end

    # He is weakened, and dies.
    until(fn -> kill(run, unit(run, @boss)) && unit(run, @boss) == nil end)
    await_success(run, 31_477)
  end

  test "a fissure shows nothing to a player whose light is off, and opens for one whose light is on",
       %{run: run} do
    to_the_fissures(run)
    until(fn -> @helmet in auras(run) end)
    until(fn -> @light in auras(run) end)
    fissure = unit(run, @fissure)
    take_off(run, @light)
    until(fn -> @light not in auras(run) end)
    # (the script looks once a second)
    Process.sleep(1_200)
    use_unit(run, fissure)
    Process.sleep(3_000)
    assert objective(run, 1326).count == 0
    assert units(run, @sites) == []

    # The same one, with the light on again.
    use_unit(run, unit(run, @flashlight))
    until(fn -> @light in auras(run) end)
    Process.sleep(1_200)
    use_unit(run, fissure)
    await_units(run, @sites)
    assert objective(run, 1326).count == 1
  end

  test "the boss whole again after a group that ran from the darkness, and the darkness once more",
       %{run: run} do
    boss = straight_to_the_boss(run)
    go(run, boss)
    wear(run, boss, 0.45)
    await(run, 2355, :active)
    # Nobody goes to the bot: the totems stand all the same, and he is still not to be hurt.
    await(run, 2356, :active, 20_000)
    await_units(run, @totem, 4)

    # The darkness hurts who is not in the bot's light, and kills. (Its first hit comes about when the totems do.)
    until(fn -> hurt?(run) end)
    frail(run)
    until(fn -> health(run) == 0 end)
    until(fn -> units(run, @totem) == [] end, 40_000)
    until(fn -> units(run, @bot) == [] end)
    until(fn -> (b = unit(run, @boss)) && b.entity.health == b.entity.max_health end, 40_000)
    assert status(run, 2356) != :active
    assert errors(run) == []
  end
end
