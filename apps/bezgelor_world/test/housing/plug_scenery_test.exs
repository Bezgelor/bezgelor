defmodule BezgelorWorld.Housing.PlugSceneryTest do
  @moduledoc """
  The Eldan Statue (HousingPlugItem 90), the Warhorn (210), the Low-Grav Pad (102), the Outhouse (184), the Granok Trailer
  (164), the Darkspur Floor Piano (352), the Pumera Matriarch Den (538), the Bot Workshop (266) and the Science Lab (192),
  pure (#1020): the units their plugs stand and the client data their scripts name. The same plugs in a residence are in
  `PlugSceneryFlowTest`.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Housing, as: Data
  alias BezgelorData.{Names, Store}
  alias BezgelorWorld.Housing.Plugs

  alias BezgelorWorld.Scripts.Housing.{
    Blessings,
    BotWorkshop,
    FloorPiano,
    GranokTrailer,
    LowGravPad,
    Outhouse,
    PumeraDen,
    ScienceLab
  }

  # Spell4EffectType Proxy and UnitPropertyModifier.
  @proxy 26
  @property 11

  # A plug's units about {0, 0, 0}.
  defp units(plug, facing \\ 2), do: Plugs.prop_unit_spawns(7, 2, plug, facing, {0.0, 0.0, 0.0})

  defp places(units, creature_id),
    do: for(%{creature_id: ^creature_id, position: [x, y, z]} <- units, do: {x, y, z})

  defp description(creature_id) do
    {:ok, creature} = Store.get_creature_full(creature_id)
    creature.description
  end

  # Does one of a plug's units stand within `reach` m of the middle of the metre it was recorded in?
  defp near?(units, creature_id, {x, z}, reach) do
    units
    |> places(creature_id)
    |> Enum.any?(fn {ux, _, uz} ->
      :math.sqrt((ux - x - 0.5) ** 2 + (uz - z - 0.5) ** 2) <= reach
    end)
  end

  test "the 1x1 plugs stand the same units at every facing, the Bot Workshop in the cell of facing 2 alone" do
    counts = %{
      "Eldan Statue" => {90, 4},
      "Warhorn" => {210, 3},
      "Low-Grav Pad" => {102, 4},
      "Outhouse" => {184, 2},
      "Granok Trailer" => {164, 1},
      "Darkspur Floor Piano" => {352, 29},
      "Pumera Matriarch Den" => {538, 1},
      "Science Lab" => {192, 2}
    }

    for {name, {plug, count}} <- counts, facing <- 0..3 do
      assert Data.name(Data.plug(plug)) == name
      assert length(units(plug, facing)) == count, "#{name} at facing #{facing}"
    end

    assert Data.name(Data.plug(266)) == "Bot Workshop"
    assert for(facing <- 0..3, do: length(units(266, facing))) == [0, 0, 2, 0]
  end

  test "the units stand by the places they were recorded at" do
    # {plug, Creature2, the metre it was recorded in, how far off a unit of it may be: by a prop too wide to use from its middle}
    recorded = [
      {90, 25_233, {-1, -1}, 2.7},
      {210, 56_144, {5, 9}, 4.1},
      {102, 41_177, {-1, 0}, 0.8},
      {184, 50_397, {5, -7}, 0.8},
      {164, 56_188, {-2, -3}, 0.8},
      {352, 42_378, {5, 7}, 0.8},
      {352, 42_378, {5, -1}, 0.8},
      {352, 42_378, {5, -8}, 0.8},
      {352, 42_379, {-8, 7}, 0.8},
      {352, 42_380, {-8, -1}, 0.8},
      {352, 42_381, {-8, -8}, 0.8},
      {266, 39_333, {4, -9}, 0.8},
      {192, 56_332, {-1, -1}, 0.8},
      {192, 56_332, {5, 3}, 0.8}
    ]

    for {plug, creature_id, metre, reach} <- recorded,
        do:
          assert(
            near?(units(plug), creature_id, metre, reach),
            "#{creature_id} of plug #{plug} at #{inspect(metre)}"
          )

    # All of them within their plot.
    for plug <- [90, 210, 102, 184, 164, 352, 538, 192],
        %{position: [x, _, z]} <- units(plug),
        do: assert(abs(x) < 16 and abs(z) < 16)

    for %{position: [x, _, z]} <- units(266), do: assert(abs(x) < 16 and abs(z) < 32)
  end

  # A client sends the use of a unit with an activate spell. The Musty Outhouse has none, and F did nothing before it.
  test "every unit whose use a script answers has an activate spell" do
    {_outhouse, handle, _seat} = Outhouse.units()
    piano = FloorPiano.units()
    den = PumeraDen.units()
    workshop = BotWorkshop.units()

    used =
      Map.keys(Blessings.blessings()) ++
        [
          handle,
          GranokTrailer.knocker(),
          ScienceLab.liquid(),
          workshop.workbench,
          workshop.station
        ] ++
        [piano.lever, piano.clear, piano.record, piano.play] ++
        [den.meat, den.matriarch, den.ward, den.lure]

    for creature_id <- used do
      {:ok, creature} = Store.get_creature_full(creature_id)
      assert creature.spell4IdActivate00 > 0, "#{creature_id} #{creature.description}"
    end
  end

  describe "the Eldan Statue and the Warhorn" do
    test "give spells of one group, an hour each, one at a time" do
      assert Map.keys(Blessings.blessings()) |> Enum.sort() == [25_233, 56_144]
      assert description(25_233) =~ "Statue"
      assert description(56_144) =~ "Warhorn"

      # The four the player told of: regeneration, resistance, damage and speed.
      assert length(Blessings.blessings()[25_233]) == 4

      for {_unit, spells} <- Blessings.blessings(), spell <- spells do
        assert spell in Blessings.group()
        assert [_ | _] = rows = Store.get_spell4_effects(spell)
        assert Enum.any?(rows, &(&1.durationTime == 3_600_000)), "#{spell}"
      end
    end
  end

  describe "the Low-Grav Pad" do
    test "binds its four pads to the cell's, each drawn by its own prop" do
      pads = units(102)
      assert Enum.map(pads, & &1.creature_id) |> Enum.uniq() == LowGravPad.pads()
      props = Enum.map(pads, & &1.active_prop_id)
      assert props == Enum.uniq(props) and Enum.all?(props, &(&1 > 0))
      assert description(41_177) =~ "Low-Grav Center Pad - Housing"

      assert Enum.any?(
               Store.get_spell4_effects(LowGravPad.low_grav()),
               &(&1.effectType == @property)
             )
    end

    test "a pad reaches who stands on it, and the low gravity holds over the plot and in the air beside it" do
      pad = {10.0, 5.0, 10.0}
      assert LowGravPad.on_pad?({11.5, 5.5, 10.0}, pad)
      refute LowGravPad.on_pad?({13.0, 5.5, 10.0}, pad)
      refute LowGravPad.on_pad?({10.0, 9.0, 10.0}, pad)

      # Out over the plot, up in the sky; in the air beside it; and down beside it.
      assert LowGravPad.keeps?({20.0, 60.0, 10.0}, pad)
      assert LowGravPad.keeps?({40.0, 30.0, 10.0}, pad)
      refute LowGravPad.keeps?({40.0, 5.5, 10.0}, pad)
    end
  end

  describe "the Outhouse" do
    test "its door is drawn by the cell, and it is used from before it" do
      {outhouse, handle, _seat} = Outhouse.units()
      assert [{x, _, z} = before] = places(units(184), handle)
      assert [door] = places(units(184), outhouse)

      # The one that is used is nearer the middle of the cell, on the door's side of the one on it, and who stands
      # there is not inside.
      assert :math.sqrt(x ** 2 + z ** 2) < :math.sqrt(elem(door, 0) ** 2 + elem(door, 2) ** 2)
      assert BezgelorWorld.Script.Context.distance(before, door) > Outhouse.inside_m()

      assert for(%{active_prop_id: prop} <- units(184), do: prop) |> length() == 1
    end

    test "its bar holds Flush Toilet, Use Spray and Cancel" do
      assert Enum.any?(Store.get_spell4_effects(Outhouse.bar()), &(&1.dataBits00 == 453))
      assert Outhouse.cancel() == 45_358
    end
  end

  test "every line from the Granok Trailer is one of the client's" do
    assert description(GranokTrailer.knocker()) =~ "Knocker"
    assert length(GranokTrailer.lines()) > 3
    for text <- GranokTrailer.lines(), do: assert(Names.text(text) not in [nil, ""])
  end

  describe "the Darkspur Floor Piano" do
    test "has 37 notes in a row over three octaves, the last of one the first of the next" do
      notes = for octave <- 0..2, semitone <- 0..12, do: FloorPiano.note(octave, semitone)
      assert Enum.uniq(notes) |> Enum.sort() == Enum.to_list(20_411..20_447)
      assert FloorPiano.note(0, 12) == FloorPiano.note(1, 0)
      assert FloorPiano.note(1, 12) == FloorPiano.note(2, 0)
    end

    test "its keys are an octave: the black ones are the sharps, and the pitch rises from one end to the other" do
      keys = Plugs.piano_keys()
      assert for({semitone, _, _, _} <- keys, do: semitone) == Enum.to_list(0..12)
      assert for({semitone, _, false, _} <- keys, do: semitone) == [1, 3, 6, 8, 10]
      along = for {_, _, _, {_x, z}} <- keys, do: z
      assert along == Enum.sort(along, :desc)

      # Each is a unit on the prop the cell draws for it.
      bound = for %{creature_id: 42_382, active_prop_id: prop} <- units(352), do: prop
      assert length(Enum.uniq(bound)) == 13
      assert Enum.sort(bound) == Enum.sort(for {_, prop, _, _} <- keys, do: prop)
    end

    test "a player on a key is on that one and no other, a black one over the white ones; beside or over them on none" do
      # (the black keys lie over the far two thirds of the white ones)
      for {semitone, _prop, white?, {x, z}} <- Plugs.piano_keys(),
          do: assert(FloorPiano.key_at({if(white?, do: 2.0, else: x), 1.6, z}) == semitone)

      # The near end of the white keys, past the black ones, is white all along.
      near = for z <- -110..110, key = FloorPiano.key_at({2.5, 1.7, z / 10}), uniq: true, do: key
      assert Enum.sort(near) == [0, 2, 4, 5, 7, 9, 11, 12]

      assert FloorPiano.key_at({-0.7, 6.0, 9.9}) == nil
      assert FloorPiano.key_at({-0.7, 0.2, 9.9}) == nil
      assert FloorPiano.key_at({5.4, 1.6, 0.0}) == nil
      assert FloorPiano.key_at({-0.7, 1.6, 13.0}) == nil
    end

    test "has a lever and a light for each octave, side by side" do
      %{lever: lever, light: light, clear: clear, record: record, play: play} = FloorPiano.units()

      octaves = fn id ->
        for({_, _, z} <- places(units(352), id), do: FloorPiano.octave_at(z)) |> Enum.sort()
      end

      # A lever twice: on its prop, and over it, where it is used.
      assert octaves.(lever) == [0, 0, 1, 1, 2, 2]
      assert octaves.(light) == [0, 1, 2]

      for {id, name} <- [{lever, "Octave"}, {clear, "Clear"}, {record, "Record"}, {play, "Play"}],
          do: assert(description(id) =~ name)
    end
  end

  describe "the Pumera Matriarch Den" do
    test "each meal brings a cub and the text that counts it, and the fifth the achievement's" do
      assert PumeraDen.most() == 5

      cubs = %{
        1 => "one cub",
        2 => "two cubs",
        3 => "three cubs",
        4 => "four cubs",
        5 => "five cubs"
      }

      for {meals, words} <- cubs do
        assert Names.text(PumeraDen.health_text(meals)) =~ words
        assert Enum.count(PumeraDen.members(meals, false, true), &match?({:cub, _}, &1)) == meals
      end

      assert Names.text(PumeraDen.health_text(0)) =~ "average health"

      assert %{achievementTypeId: 12} = Store.get_achievement(PumeraDen.achievement()) |> elem(1)
    end

    test "a den whose pumeras were sent away holds the lure alone; every member has a place in the cell" do
      assert PumeraDen.members(4, true, true) == [:lure]
      assert :meat not in PumeraDen.members(2, false, false)

      for meals <- 0..5,
          away? <- [true, false],
          member <- PumeraDen.members(meals, away?, true) do
        assert {{x, _, z}, _yaw} = PumeraDen.places()[member]
        assert abs(x) < 16 and abs(z) < 16
      end

      for {_, id} <- PumeraDen.units(), do: assert(description(id) =~ "Pumera Matriarch Den")
    end
  end

  test "the Bot Workshop's station has a friendly construct and a hostile one" do
    %{workbench: workbench, station: station, friendly: friendly, hostile: hostile} =
      BotWorkshop.units()

    assert for(%{creature_id: id} <- units(266), do: id) == [workbench, station]
    assert description(friendly) =~ "Construct Friendly"
    assert description(hostile) =~ "Construct Hostile"

    # Luminai and Cassian players, Dominion and Exile.
    for faction <- [166, 167] do
      {:ok, %{factionId: theirs}} = Store.get_creature_full(friendly)
      assert BezgelorWorld.Faction.disposition(theirs, faction) != :hostile
      {:ok, %{factionId: foe}} = Store.get_creature_full(hostile)
      assert BezgelorWorld.Faction.disposition(foe, faction) == :hostile
    end
  end

  test "the Science Lab's accidents are three looks of five minutes" do
    assert description(ScienceLab.liquid()) =~ "Bubbling"
    assert length(ScienceLab.accidents()) == 3
    assert BotWorkshop.spells().disguise in ScienceLab.disguises()

    for spell <- ScienceLab.accidents(),
        do:
          assert(
            Enum.any?(
              Store.get_spell4_effects(spell),
              &(&1.durationTime == 300_000 or &1.effectType == @proxy)
            )
          )
  end
end
