defmodule BezgelorWorld.LiveEvents.WinterfestFerrisWheelTest do
  @moduledoc """
  The Ferris Wheel station of the SuperMall in the Sky (public event 679, world 3094), one of the
  stations the mall's run draws: the Festive Slank Nests (PublicEventObjective 4488, type 3, count
  14, the nests of TargetGroup 12343), the unique Mall Slank (4489, TargetGroup 12400) and the
  Festive Slanks and Nest Slanks (4566, count 20, TargetGroup 12344), found "outside at the Ferris
  Wheel Heights" through the gather marker of objective 4567.

  The units the station counts must stand in the mall's instance
  (`instances/protostar-supermall.json`), and there must be enough of them for the counts: a unit
  the world never places, or too few of them, makes the station impossible to finish, which no
  test of the rule alone shows. The station's own behaviour (the 679 lines, the capture ability,
  the success and the timeout of 4488 at 140 s and of 4489 at 60 s) is in
  `winterfest_ferris_wheel_station_test.exs`.
  """
  use ExUnit.Case, async: true

  @instance Path.expand(
              "../../../bezgelor_data/priv/data/instances/protostar-supermall.json",
              __DIR__
            )

  # TargetGroup 12343 (type 1): the three Festive Slank Nests of objective 4488.
  @nests [68_124, 68_140, 68_141]
  # TargetGroup 12344 (type 1): Festive Slank 68121, Mall Slank 68123, Nest Slank 72562 (objective 4566);
  # 68123 is also TargetGroup 12400, the unique Mall Slank of objective 4489. The Nest Slanks (72562) are not
  # placed: a destroyed nest lets them out (`BezgelorWorld.Scripts.Winterfest.FerrisSlanks`, tested in
  # `winterfest_ferris_slanks_test.exs`).
  @slanks [68_121, 68_123]
  @nest_slank 72_562
  # Creature 68397, "Gather Marker PO4567 Slanks": where the gather objective 4567 sends the players.
  @gather_marker 68_397

  defp placed do
    @instance
    |> File.read!()
    |> Jason.decode!()
    |> Map.fetch!("spawns")
    |> MapSet.new(& &1["creature_id"])
  end

  # How many units of each Creature2 id the instance places.
  defp counts do
    @instance
    |> File.read!()
    |> Jason.decode!()
    |> Map.fetch!("spawns")
    |> Enum.frequencies_by(& &1["creature_id"])
  end

  for {label, ids} <- [nests: @nests, slanks: @slanks, gather_marker: [@gather_marker]],
      id <- ids do
    test "Ferris Wheel: #{label} creature #{id} is placed in the SuperMall's instance" do
      assert MapSet.member?(placed(), unquote(id)),
             "creature #{unquote(id)} (#{unquote(label)} of the Ferris Wheel station) is placed nowhere in " <>
               "protostar-supermall.json; the station cannot be played without it"
    end
  end

  test "the station places enough nests and slanks for the counts it asks for" do
    # Objective 4488 destroys 14 nests, and a destroyed nest does not come back: 14 are placed.
    nests = @nests |> Enum.map(&counts()[&1]) |> Enum.sum()
    assert nests == 14, "the mall places #{nests} nests for the 14 that objective 4488 destroys"

    # Objective 4566 captures 20 of the Festive Slanks and Nest Slanks together, and a slank counts
    # once (`once_per_unit`, and its net holds it): 24 Festive Slanks are placed, enough for the 20 without
    # one nest destroyed. The Nest Slanks are not placed: a destroyed nest lets them out.
    slanks = counts()[68_121]

    assert slanks == 24,
           "the mall places #{slanks} Festive Slanks for the 20 objective 4566 counts"

    assert counts()[@nest_slank] == nil,
           "the mall places #{counts()[@nest_slank]} Nest Slanks (72562) from the start; a destroyed nest lets them out"

    # The unique Mall Slank stands once.
    assert counts()[68_123] == 1, "the Mall Slank is placed #{counts()[68_123]} times"
  end
end
