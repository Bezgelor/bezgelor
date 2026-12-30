defmodule BezgelorWorld.Expeditions.MeltingPotTest do
  @moduledoc """
  The Melting Pot (housing expedition 341, world 1896, public event 331) cooked by one character in the real zone
  (`BezgelorWorld.Test.ExpeditionRun`): a recipe to its gold medal, the same seven in another order, the heat, and the hungry
  Skeech.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.Test.ExpeditionRun

  alias BezgelorProtocol.Packets.World.{ServerHazardList, ServerStoryPanelCustomShow}
  alias BezgelorWorld.Crafting.LootBags
  alias BezgelorWorld.Housing.Expeditions
  alias BezgelorWorld.Test.{PlotPlayer, PlugHome}

  @moduletag timeout: 300_000

  @pot 38_735
  @carrying 41_028
  @skeech 48_982
  @soup 38_795
  @chef 66_156
  @book 66_216

  @gather 1893
  @too_hot 3289
  @recipe 4390
  @fend_off 1963

  @slime 38_737
  @shell 38_744
  @honey 38_793
  # Veggie Skeech Soup, the fourth of the nine: Slime, Stone, Shell, Musty, Husk, Honey, Stalk.
  @veggie [@slime, 38_742, @shell, 38_770, 38_773, @honey, 38_800]
  @veggie_meal 49_462
  @veggie_line 623_512

  @dyes 37_107
  @decor [48_398, 48_403, 49_434]
  @soup_to_nuts 5616
  @gross 5617

  setup do
    PlugHome.build_fast()
    run = start(Expeditions.for_world(1896), 20)
    await(run, @gather, :active)
    {:ok, run: run}
  end

  # -- a cook's steps ------------------------------------------------------------------

  defp state(run) do
    [state] =
      for {_, %{state: %{thrown: _} = s}} <- :sys.get_state(run.pid).scripts.instances, do: s

    state
  end

  defp put(run, changes) do
    :sys.replace_state(run.pid, fn z ->
      update_in(z.scripts.instances, fn instances ->
        Map.new(instances, fn
          {key, %{state: %{thrown: _}} = i} -> {key, update_in(i.state, &Map.merge(&1, changes))}
          other -> other
        end)
      end)
    end)

    run
  end

  defp carrying?(run), do: @carrying in auras(run)

  defp take(run, ingredient) do
    use_unit(run, unit!(run, ingredient))
    until(fn -> carrying?(run) end, 6_000, fn -> "nothing taken: #{inspect(auras(run))}" end)
    run
  end

  defp stir(run) do
    before = state(run)
    win(run, unit!(run, @pot))
    until(fn -> state(run).heat < before.heat or state(run).thrown != before.thrown end, 5_000)
    run
  end

  defp throw_in(run, ingredient) do
    n = length(state(run).thrown)
    run |> take(ingredient) |> stir()
    until(fn -> length(state(run).thrown) == n + 1 end, 5_000)
    refute carrying?(run)
    run
  end

  defp to_the_end(run) do
    for id <- [@gather, @fend_off], do: await(run, id, :succeeded)
    assert objective(run, @gather).count == 1000
    await(run, 3288, :active)
    out_of_time(run, 3288)
    await(run, 1894, :active)
    [soup] = await_units(run, @soup)
    kill(run, soup)
    await(run, 3284, :active)
    await_units(run, @chef)

    until(fn -> ended?(run) end, 60_000, fn ->
      "the chef at #{inspect(unit(run, @chef))}, #{inspect(errors(run))}"
    end)

    assert errors(run) == []
  end

  defp said(run), do: for({:say, _, {:text_id, line}} <- log(run), do: line)
  defp awarded(run), do: for(a <- log(run), elem(a, 0) == :award, do: Tuple.delete_at(a, 1))

  defp panels(run),
    do: for({:packet, _, %ServerStoryPanelCustomShow{text_id: text}} <- log(run), do: text)

  defp meters(run),
    do:
      for(
        {:packet, _, %ServerHazardList{hazards: hazards}} <- log(run),
        do: Enum.map(hazards, &{&1.hazard_id, trunc(&1.meter)})
      )

  # -- the runs ------------------------------------------------------------------------

  test "a recipe in its order, the simmering, the Sentient Soup and the chef: gold and the recipe's meal",
       %{run: run} do
    # Whoever carries one ingredient takes no other.
    take(run, @slime)
    use_unit(run, unit!(run, @honey))
    Process.sleep(2_500)
    assert state(run).carried == %{run.guid => @slime}
    stir(run)
    refute carrying?(run)
    assert objective(run, @gather).count == 143

    # What it was comes out of the pot.
    assert length(await_units(run, 38_740, 3)) == 3

    for ingredient <- tl(@veggie) do
      assert status(run, @recipe) == :active
      throw_in(run, ingredient)
    end

    await(run, @recipe, :succeeded)
    to_the_end(run)

    assert status(run, @too_hot) == :succeeded
    assert said(run) == [@veggie_line]
    assert awarded(run) == [{:award, @soup_to_nuts, 3}]
    until(fn -> items(run)[@veggie_meal] == 1 end, 15_000, fn -> inspect(items(run)) end)
    assert items(run)[@dyes] == 1
    assert [1] = for(d <- @decor, n = items(run)[d], do: n)
    assert renown(run) == 500
    assert errors(run) == []
  end

  test "the seven of a recipe in another order: the recipe is lost with the first, silver, and the chef names the flavour",
       %{run: run} do
    [first | rest] = Enum.reverse(@veggie)
    throw_in(run, first)
    await(run, @recipe, :failed)
    for ingredient <- rest, do: throw_in(run, ingredient)

    to_the_end(run)

    assert status(run, @too_hot) == :succeeded
    # (crunchy: the shell and the husk; the other five taste each of something else)
    assert said(run) == [623_533]
    assert awarded(run) == []
    until(fn -> items(run)[@dyes] == 1 end, 15_000, fn -> inspect(items(run)) end)
    assert [1] = for(d <- @decor, n = items(run)[d], do: n)
    assert Enum.all?(49_448..49_467, &(items(run)[&1] == nil))
    assert renown(run) == 500
  end

  test "the soup heats up by itself, each stir cools it, and one that got too hot stays burnt", %{
    run: run
  } do
    until(fn -> state(run).heat >= 3 end)
    assert {242, 3} in List.flatten(meters(run))
    put(run, %{heat: 50})
    await(run, @too_hot, :active)
    stir(run)
    # (no ingredient: it is only cooler)
    assert state(run).heat in 35..40
    assert state(run).thrown == []
    until(fn -> objective(run, @too_hot).count in 35..45 end)

    put(run, %{heat: 98})
    await(run, @too_hot, :failed)
    stir(run)
    until(fn -> state(run).heat < 95 end)

    # A recipe does not save it: nobody eats that, and it is worth bronze, which pays nothing.
    put(run, %{thrown: Enum.reverse(Enum.take(@veggie, 6)), soup: 6 * 143})
    throw_in(run, List.last(@veggie))
    await(run, @recipe, :succeeded)
    to_the_end(run)
    assert [line] = said(run)
    assert line in [623_548, 623_549]
    assert awarded(run) == [{:award, @gross}]
    # (the meter is gone with the simmering)
    assert List.last(meters(run)) == []

    # (the goods of silver are given in the zone's step in which the run ends)
    Process.sleep(2_000)
    assert Map.take(items(run), [@dyes, @veggie_meal | @decor]) == %{}
    assert renown(run) == 0
  end

  test "each decor a run can give is an item that goes into the decor crate" do
    {:ok, json} =
      File.read(
        Application.app_dir(:bezgelor_data, "priv/data/instances/housing-melting-pot.json")
      )

    decor = for [item, _weight] <- Jason.decode!(json)["expedition"]["rewards"]["decor"], do: item
    assert Enum.sort(decor) == @decor
    assert for(d <- decor, BezgelorData.Housing.item_decor(d) == nil, do: d) == []
  end

  test "a hungry Skeech walks up and eats until somebody fights it; the books show the recipes",
       %{run: run} do
    put(run, %{soup: 500, seconds: 24})
    [skeech] = await_units(run, @skeech)
    # It wants the soup, not the cook who stands in its way.
    go(run, skeech)

    until(fn -> 623_259 in panels(run) end, 30_000, fn ->
      "the Skeech at #{inspect(unit!(run, @skeech).entity.position)}"
    end)

    assert unit!(run, @skeech).ai.state in [:idle, :wandering]
    until(fn -> state(run).soup < 470 end)
    until(fn -> objective(run, @gather).count == state(run).soup end)

    skeech = unit!(run, @skeech)
    go(run, skeech)
    wear(run, skeech, 0.9)
    until(fn -> unit!(run, @skeech).ai.state == :combat end)
    Process.sleep(1_100)
    left = state(run).soup
    Process.sleep(2_500)
    assert state(run).soup == left
    kill(run, unit!(run, @skeech))

    books = await_units(run, @book, 9)
    for book <- books, do: use_unit(run, book)
    texts = [623_710, 623_711, 623_734, 624_075, 624_076, 624_077, 624_078, 624_079, 624_080]

    until(fn -> Enum.sort(panels(run) -- [623_259]) == texts end, 5_000, fn ->
      inspect(panels(run))
    end)

    assert errors(run) == []
  end

  test "who falls drops what they carry", %{run: run} do
    throw_in(run, @slime)
    take(run, @honey)
    [splorg | _] = await_units(run, 38_740, 3)
    go(run, splorg)
    frail(run)
    until(fn -> health(run) == 0 end, 20_000)
    until(fn -> state(run).carried == %{} end)
    refute carrying?(run)
  end

  test "who leaves takes neither the ingredient nor the meter along", %{run: run} do
    take(run, @slime)
    assert MapSet.member?(state(run).meters, run.guid)
    PlotPlayer.exit(run.player)
    until(fn -> state(run).carried == %{} end)
    assert state(run).meters == MapSet.new()
    assert {:remove_aura, run.guid, @carrying} in log(run)
    guid = PlotPlayer.session(run.player).entity_guid
    home = run.player |> PlotPlayer.zone() |> PlotPlayer.zone_pid() |> :sys.get_state()
    refute @carrying in for({_, a} <- home.player_info[guid][:auras] || %{}, do: a.spell4_id)
  end

  test "each Happy Skeech Meal holds its recipe's food and one plushie" do
    for {bag, food} <- Enum.zip([49_448 | Enum.to_list(49_460..49_467)], 49_451..49_459) do
      assert %{items: [{^food, 1}], pick: pick} = LootBags.contents(bag)
      cook = %{class: 1, level: 20}
      assert LootBags.roll_pick(pick, cook, fn -> 0.0 end) == [{49_378, 1}]
      assert LootBags.roll_pick(pick, cook, fn -> 0.999 end) == [{49_424, 1}]
    end
  end
end
