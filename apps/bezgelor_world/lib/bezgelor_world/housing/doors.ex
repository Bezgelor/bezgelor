defmodule BezgelorWorld.Housing.Doors do
  @moduledoc """
  The house door, pure: what the client reports of it and where using it takes
  the player.

  ## What the client does (decompiled client; the dev log of a real session)

  The house's door is decor the client attaches itself, from the door id in
  ServerHousingResidences (`0x1405abf80`). For each such decor it sends
  ClientHousingPlaceDecor (`0x1405ae1c0`: residence, the decor's id, its
  HousingDecorInfo id, operation, position and rotation), once for the door
  outside and once for the door inside the house (a real session sent the
  door decor 633 at (1487.9, -711.7, 1440.8) and at (1482.4, -811.4, 1444.5),
  a hundred metres lower, with the same rotation). The Remodel panel's preview
  of a door or entryway sends it too, with decor id 0 and the preview's own
  places (a dev session, 2026-12-18: on entry, door 673, 674 or 947 with any
  entryway, decor id 1 at (1480.3, -711.9, 1440.6) and
  0x8000000000000001 at (1483.3, -895.6, 1440.2); picking a door in the panel,
  decor id 0 at (1474.8 to 1476.2, -715.3, 1439.0), three to six metres off the
  door, and no report with the real id after the remodel). The decor names an active
  prop, Creature2 72338 (an invisible character); the server is to spawn the
  unit at the reported place and tell the client which decor it belongs to
  (ServerHousingAttachUnitToDecorItem, `0x1405ae900`, which finds the decor by
  its id and attaches the unit). A unit attached to a decor of the door's kind
  carries the client's "HousingDoor" overhead marker (the entry of the
  client's overhead table whose click handler, `0x14039d730`, sends
  ClientHousingDoorInteraction `0x052F` with the residence and plays the door
  sound).

  The server's part of `0x052F` is the move: from outside to the inside door,
  from inside to the outside door. HousingResidenceInfo's WorldLocation2 Inside
  and Outside rows are those two places in the plug's own world; in the sky
  world they are the places the client reports (the offsets between a row's two
  places and the two reported places agree to 0.1 m).

  ## Designed

  * Which door is inside: the lower one (the interior is a hundred metres
    below the house in every row; the columns "Inside" and "Outside" are
    swapped in some rows).
  * The player arrives on the other door's place, facing as the row's
    WorldLocation2 does: the reported door rotation's yaw going in, turned
    half a circle going out (rows 22: inside yaw +90 degrees, outside -90
    degrees, the door +90).
  """

  alias BezgelorData.Housing, as: Data
  alias BezgelorWorld.Housing.Exterior

  # Plot 0 of the residence property: the placement origin (`Housing.Rules`).
  @origin_x 1472.0
  @origin_z 1440.0
  @reach 250.0
  @y_min -1100.0
  @y_max -500.0
  # Below every house and every room under a plot: the lowest interior of a house on offer is at -1009.0 (plug
  # 534), the lowest floor of a plug's room at -1051.3 (the Protostar Mini-House's), the ground is at -714.75.
  @void_y -1100.0

  @type door :: %{
          decor_id: non_neg_integer(),
          decor_info_id: non_neg_integer(),
          position: {float(), float(), float()},
          rotation: {float(), float(), float(), float()},
          guid: non_neg_integer() | nil
        }

  @doc """
  Check a ClientHousingPlaceDecor against residence `r`: it must name the
  residence's current door decor, which has an active prop, and a place in the
  house's plot, and not be the Remodel panel's preview (decor id 0, `:preview`).
  `{:ok, door}` (without a unit) or `{:error, reason}`.
  """
  @spec validate(map(), map()) :: {:ok, door()} | {:error, atom()}
  def validate(r, %{residence: {_, rid}, decor_info_id: info, floats: [x, y, z, qx, qy, qz, qw]} = req) do
    cond do
      rid != r.id -> {:error, :other_residence}
      req.decor_id == 0 -> {:error, :preview}
      info == 0 or info != Exterior.parts(r).door -> {:error, :not_the_door}
      not active_prop?(info) -> {:error, :no_active_prop}
      abs(x - @origin_x) > @reach or abs(z - @origin_z) > @reach -> {:error, :out_of_plot}
      y < @y_min or y > @y_max -> {:error, :out_of_plot}
      true ->
        {:ok,
         %{
           decor_id: req.decor_id,
           decor_info_id: info,
           position: {x, y, z},
           rotation: {qx, qy, qz, qw},
           guid: nil
         }}
    end
  end

  def validate(_r, _req), do: {:error, :malformed}

  # Creature2 "Concealed Door": 47115 ("Opening") for the door outside, 47118 ("Exiting") for the
  # door inside; both with the generic Activate spell (Spell4 1817, 2 s, 3 m).
  @unit_outside 47_115
  @unit_inside 47_118
  # The interior is a hundred metres below the house; below this much under the plot's ground a
  # place is inside.
  @inside_depth 50.0

  @doc "The door unit's creature for a place at height `y` on a plot whose ground is at `ground`."
  @spec unit_creature(number(), number()) :: non_neg_integer()
  def unit_creature(y, ground), do: if(inside?(y, ground), do: @unit_inside, else: @unit_outside)

  @doc "Is height `y` inside the house, on a plot whose ground is at `ground`?"
  @spec inside?(number(), number()) :: boolean()
  def inside?(y, ground), do: y < ground - @inside_depth

  @doc "Is height `y` in the house: inside (`inside?/2`), and not fallen below every house (`below_houses?/1`)?"
  @spec in_house?(number(), number()) :: boolean()
  def in_house?(y, ground), do: inside?(y, ground) and not below_houses?(y)

  @doc "Is height `y` below the floor of every house and of every room under a plot?"
  @spec below_houses?(number()) :: boolean()
  def below_houses?(y), do: y < @void_y

  @doc "The active prop creature of a decor, or nil."
  @spec active_prop(non_neg_integer()) :: non_neg_integer() | nil
  def active_prop(decor_info_id) do
    case Data.decor(decor_info_id) do
      %{creature2IdActiveProp: c} when c > 0 -> c
      _ -> nil
    end
  end

  defp active_prop?(decor_info_id), do: active_prop(decor_info_id) != nil

  @doc """
  Where using the door takes a player standing at `player_position`: the
  other door's place, as a teleport location (`%{position, rotation}`; the
  zone and world stay), or an error: `:no_doors` before the client has
  reported them, `:one_door` when the other side is not known.
  """
  @spec destination([door()], {number(), number(), number()}) ::
          {:ok, map()} | {:error, :no_doors | :one_door}
  def destination([], _position), do: {:error, :no_doors}
  def destination([_], _position), do: {:error, :one_door}

  def destination(doors, {_, py, _}) do
    [inside, outside] = doors |> Enum.sort_by(fn %{position: {_, y, _}} -> y end) |> Enum.take(2)
    {_, iy, _} = inside.position
    {_, oy, _} = outside.position

    if abs(py - iy) < abs(py - oy) do
      {:ok, arrival(outside, :outside)}
    else
      {:ok, arrival(inside, :inside)}
    end
  end

  @doc "Which side of the house a player at `position` is on (`:inside`, `:outside`), or nil when not known."
  @spec side([door()], {number(), number(), number()}) :: :inside | :outside | nil
  def side(doors, {_, py, _}) when length(doors) >= 2 do
    [inside, outside | _] = Enum.sort_by(doors, fn %{position: {_, y, _}} -> y end)
    {_, iy, _} = inside.position
    {_, oy, _} = outside.position
    if abs(py - iy) < abs(py - oy), do: :inside, else: :outside
  end

  def side(_, _), do: nil

  defp arrival(%{position: position, rotation: quaternion}, side) do
    {yaw, _, _} = BezgelorProtocol.Teleport.to_euler(quaternion)
    yaw = if side == :outside, do: yaw + :math.pi(), else: yaw
    %{position: position, rotation: {yaw, 0.0, 0.0}, side: side}
  end
end
