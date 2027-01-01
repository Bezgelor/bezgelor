defmodule BezgelorWorld.Quest.RiggedDrills do
  @moduledoc """
  What "Wield the Lightning" (Farside, the Plasmic Equalizer; Exile Quest2 6169, Dominion 6501) makes of the six Power
  Drills 44567.

  A recording of the live game (https://www.youtube.com/watch?v=vepsji3-5TI&t=1416) shows a red charge come to the arm of a
  planted drill's pod, and from the detonation on the drill and its pod black with embers. The client's Creature2 has a unit
  for each, and no capture has either:

    * 54651 "Farside - Tract 2 - Q6169 Q6501 - Elect-Bomb", a bundle of dynamite. Visibility prerequisite 24629: the unit's own
      checklist bit in the first step set, and the quest neither achieved nor completed;
    * 54665 "Farside - Tract 2 - Q6169 Q6501 - Drill Smolder", a unit without a body that carries a burnt ground with embers.
      Visibility prerequisite 24646: the quest achieved or completed.

  So one of each stands at each drill from the start, with the drill's checklist index, as the fires of
  `BezgelorWorld.Quest.BurnedUnits` do, and `BezgelorWorld.Zone.VisibilityGates` shows them by those two prerequisites: the
  bomb to who planted it there, the burnt drills to who set the bombs off. No quest counts either of them.

  Where (docs/design/designed-values.md, Quests: "The bombs on the Power Drills"): the smoulder on the drill's own spot. The bomb
  lies on the arm of the pod the drill stands on, the map's `prp_floor_pod_base_000`: one arm a pod, its end 5.3 m from the
  middle and 6.5 m above the foot. The recording shows one of the six; the other five are the same place of the same prop.
  """

  @drill 44_567
  @bomb 54_651
  @smoulder 54_665

  # The end of the arm of each drill's pod, and the bomb's yaw there (the arm's and a quarter turn).
  @arms [
    {[3065.21, -654.71, -6111.98], -3.133},
    {[3053.55, -654.71, -6088.83], 2.284},
    {[3033.25, -654.71, -6071.84], 1.615},
    {[2956.81, -654.71, -6109.05], 1.615},
    {[2973.23, -654.71, -6155.81], -0.045},
    {[2964.98, -654.71, -6127.92], -0.533}
  ]
  # A drill is 5.2 to 6.7 m from the arm of its own pod and more than 21 m from any other.
  @own_arm 10.0

  @doc "The spawn definitions of a bomb and a smoulder for each drill of `defs`, with the drill's checklist index."
  @spec spawn_defs([map()]) :: [map()]
  def spawn_defs(defs) do
    for %{creature_id: @drill, quest_checklist_idx: bit, position: at} = drill <- defs,
        bit in 0..31,
        def <- [unit(@smoulder, at, drill.rotation, bit) | bomb(at, bit)],
        do: def
  end

  defp bomb(at, bit) do
    for {arm, yaw} <- @arms, distance(arm, at) < @own_arm do
      # The arm's end, whatever the client has loaded below it.
      @bomb |> unit(arm, [yaw, 0.0, 0.0], bit) |> Map.put(:keep_height, true)
    end
  end

  # (Like every spawn def it names its factions, here none: the unit's own come from its creature row.)
  defp unit(creature_id, position, rotation, bit) do
    %{
      creature_id: creature_id,
      entity_type: 10,
      position: position,
      rotation: rotation,
      quest_checklist_idx: bit,
      designed: true,
      faction1: nil,
      faction2: nil
    }
  end

  defp distance([ax, ay, az], [bx, by, bz]),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)
end
