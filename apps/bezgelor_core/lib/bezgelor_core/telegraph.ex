defmodule BezgelorCore.Telegraph do
  @moduledoc """
  Telegraph placement and hit testing, ported from NexusForever `Telegraph` and
  `MathsExtensions`.

  A telegraph is a TelegraphDamage entry placed at a caster's position and yaw,
  shifted by the entry's position/rotation offsets. `inside?/3` tests whether a
  unit (position + hit radius) is inside the shape. Distances and angles are 2D
  in the X/Z plane, as in NexusForever; yaw is the first rotation component.

  Shapes (TelegraphDamage.damageShapeEnum): Circle 0, Ring 1, Square 2, Cross 3,
  Cone 4, Pie 5, Rectangle 7, LongCone 8. Shape 6 is the Ellipsoid (the client's own test spell 48142
  "[BUG] Test Ellipsoid Telegraphs"); like NexusForever, it hits nothing, except the rows listed in `@ellipsoids`
  (see `inside_ellipse?/3`). Other unhandled shapes hit nothing. Ring and Cross are designed readings (NF hits
  nothing with them): a ring is the band between param00 and param01 around its
  centre (Static Wave's 63-70 m to 0-70 m, Lightning Rod's 14-100 m); a cross is
  two centred arms param00 wide and param02 long at right angles (Thunder
  Cross's X, 10 wide and 34 / 103 long; full sizes, see `inside_cross?/3`).

  A Square's param00 and param02 are its whole width and length, and a Rectangle's param00 its whole width (its
  length runs from the caster), where NexusForever reads each as the distance to either side of the middle. The
  client builds the shapes it draws in the function at 0x14054D170 (WildStar64.exe, build 16042): it halves all
  three sizes of a Square, a Cross and a Rectangle into the half sizes it draws with, moves a Rectangle ahead by half
  its length, and takes a Circle's radius and an Ellipsoid's sizes as they are. docs/design/designed-values.md,
  "Telegraphs: squares and rectangles".
  """

  @pi :math.pi()

  @circle 0
  @ring 1
  @square 2
  @cross 3
  @cone 4
  @pie 5
  @rectangle 7
  @long_cone 8
  @ellipse 6

  # Ellipsoid rows (shape 6) that hit: param00 its half width, param01 its half height, param02 its half length
  # (derived: Exanite Shards' 7403 is 2 x 14 x 2, its four decals 7096/7203/7204/7205 the same 14 high). 159 rows
  # carry the shape (168 spells, Grond's Bone Trap 60618 among them); they keep hitting nothing until each is checked
  # against retail (designed, opt-in).
  #   7403: Exanite Shards - Damage (51860), the Ruins of Kel Voreth's Forgemaster Trogun: his blades' 2 m circle.
  #   16373: Electro-Drill - Aura (87970 and its tiers, no other spell): the drill, 1.5 m to each side and 2 m along
  #   its way. Its ability's lane (16374, a rectangle) has the same 1.5 m to each side and 1.5 m of height.
  @ellipsoids [7403, 16_373]

  # A body this near (m) to a lane touches it. Many lanes begin 1 m ahead of their caster, whose hit radius is 1 m: without
  # this the rounding of the numbers decided, by the way they faced, whether Energy Auger's lane took its Engineer.
  @touch 0.01

  # Frigid Slam (Spell4 45117, the Girroks' and Crushers' slam; no other spell has these rows): four hidden squares
  # end to end ahead of the caster, struck one after the other, under the one lane the client draws (4292). Read as
  # every other square (its size plus half a hit radius) they lie over each other at the seams, and one slam struck a
  # player who stood still there twice. So a unit is on one of them when the point between its feet is on the square as
  # the row gives it, and a seam belongs to the farther square only. GitHub #2288.
  @feet_on_square [4288, 4289, 4290, 4291]

  defstruct [:telegraph_damage, :position, :yaw, caster_hit_radius: 0.0, caster_is_player: true]

  @type vec3 :: {float(), float(), float()}
  @type t :: %__MODULE__{
          telegraph_damage: map(),
          position: vec3(),
          yaw: float(),
          caster_hit_radius: float(),
          caster_is_player: boolean()
        }

  @doc """
  Place a TelegraphDamage entry at the caster's position and yaw, applying the
  entry's offsets. `opts`: `:caster_hit_radius` (default 0) and
  `:caster_is_player` (players get NexusForever's extended cone edge test).
  """
  @spec new(map(), vec3(), float(), keyword()) :: t()
  def new(telegraph_damage, position, yaw, opts \\ []) do
    %__MODULE__{
      telegraph_damage: telegraph_damage,
      position: apply_position_offsets(telegraph_damage, position, yaw),
      yaw: apply_rotation_offset(telegraph_damage, yaw),
      caster_hit_radius: Keyword.get(opts, :caster_hit_radius, 0.0) * 0.5,
      caster_is_player: Keyword.get(opts, :caster_is_player, true)
    }
  end

  @doc "Radius worth searching around the telegraph's position for candidate targets."
  @spec search_radius(t()) :: float()
  def search_radius(%__MODULE__{telegraph_damage: td}) do
    case shape(td) do
      @circle -> param(td, :param00)
      @ring -> param(td, :param01)
      @cross -> param(td, :param02) / 2 + param(td, :param00)
      s when s in [@cone, @long_cone] -> param(td, :param01)
      s when s in [@square, @rectangle] -> box_reach(td)
      # Pie: NexusForever returns 0; use its radius so candidates are found.
      @pie -> param(td, :param01)
      @ellipse -> if ellipsoid?(td), do: max(param(td, :param00), param(td, :param02)), else: 0.0
      _ -> 0.0
    end
  end

  @doc """
  How far a telegraph reaches (units), whatever the caster's facing: a circle's
  radius, a ring's, cone's or pie's outer radius, a cross's arm, a rectangle's
  length, a square's corner. This is the reach a target must be within to be hit
  at all. The entry's offsets count for a square alone, which is also used as a
  lane laid ahead of its caster (Laser Blast 60437: 12 x 130, placed 65 ahead).
  """
  @spec reach(map()) :: float()
  def reach(td) do
    case shape(td) do
      @circle -> param(td, :param00)
      @ring -> param(td, :param01)
      @cross -> param(td, :param02) / 2 + param(td, :param00)
      s when s in [@cone, @long_cone, @pie] -> param(td, :param01)
      @square -> box_reach(td) + offset_length(td)
      @rectangle -> param(td, :param02)
      @ellipse -> if ellipsoid?(td), do: max(param(td, :param00), param(td, :param02)), else: 0.0
      _ -> 0.0
    end
  end

  @doc """
  Is a unit at `position` with `hit_radius` inside the telegraph? A Rectangle takes a unit whose body touches it, the
  whole hit radius from its edge; every other shape counts half the hit radius, as NexusForever does. Retail logs show
  the whole radius for lanes (docs/design/designed-values.md, "Telegraphs: squares and rectangles").

  A piece of a lane that goes off piece after piece (`segment?` in its row, set by
  `BezgelorWorld.Spell.TelegraphRows.mark_segments/1`) counts half at its two ends, or two pieces would hit whoever stands
  near where they meet; its sides count the whole.
  """
  @spec inside?(t(), vec3(), number()) :: boolean()
  def inside?(%__MODULE__{telegraph_damage: %{segment?: true} = td} = t, position, hit_radius) do
    {along, _across} = in_frame(t, position)
    margin = hit_radius * 0.5

    along >= -margin and along <= param(td, :param02) + margin and
      inside?(%{t | telegraph_damage: %{td | segment?: false}}, position, hit_radius)
  end

  def inside?(%__MODULE__{telegraph_damage: td} = t, position, hit_radius) do
    whole_radius = hit_radius
    hit_radius = hit_radius * 0.5

    case shape(td) do
      @circle ->
        distance(t.position, position) <= param(td, :param00) + hit_radius

      s when s in [@cone, @long_cone] ->
        start = param(td, :param00) - t.caster_hit_radius
        radius = param(td, :param01) + t.caster_hit_radius
        angle = param(td, :param02) + param(td, :param00) / 2
        hit_inside_angle?(t, position, hit_radius, start, radius, angle)

      @square ->
        if feet_on_square?(td), do: on_square?(t, position), else: inside_box?(t, @square, position, hit_radius)

      @rectangle ->
        inside_box?(t, @rectangle, position, whole_radius + @touch)

      @ring ->
        d = distance(t.position, position)
        d + hit_radius >= param(td, :param00) and d - hit_radius <= param(td, :param01)

      @cross ->
        inside_cross?(t, position, hit_radius)

      @pie ->
        radius = param(td, :param01)

        if distance(t.position, position) - hit_radius > radius do
          false
        else
          not hit_inside_angle?(t, position, hit_radius, 0.0, radius, param(td, :param02))
        end

      @ellipse ->
        ellipsoid?(td) and inside_ellipse?(t, position, hit_radius)

      _ ->
        false
    end
  end

  @doc "How far ahead of where a telegraph is placed, and how far beside it, a point lies (units, as the telegraph faces)."
  @spec in_frame(t(), vec3()) :: {along :: float(), across :: float()}
  def in_frame(%__MODULE__{position: {cx, _, cz}, yaw: yaw}, {px, _, pz}) do
    a = yaw + @pi / 2
    {fx, fz} = {:math.cos(a), -:math.sin(a)}
    {dx, dz} = {px - cx, pz - cz}
    {dx * fx + dz * fz, dz * fx - dx * fz}
  end

  # From where a box is placed to its farthest corner: a square lies about that point, a rectangle ahead of it.
  defp box_reach(td) do
    length = if shape(td) == @square, do: param(td, :param02) / 2, else: param(td, :param02)
    :math.sqrt(:math.pow(param(td, :param00) / 2, 2) + length * length)
  end

  defp offset_length(td) do
    {x, z} = {param(td, :xPositionOffset), param(td, :zPositionOffset)}
    :math.sqrt(x * x + z * z)
  end

  # -- placement ---------------------------------------------------------------

  defp apply_position_offsets(td, position, yaw) do
    x_off = param(td, :xPositionOffset)
    y_off = param(td, :yPositionOffset)
    z_off = param(td, :zPositionOffset)

    if x_off == 0 and y_off == 0 and z_off == 0 do
      position
    else
      start =
        if z_off != 0, do: point_for_telegraph(position, yaw + @pi / 2, z_off), else: position

      {sx, sy, sz} = start
      point_for_telegraph({sx, sy + y_off, sz}, yaw + @pi, x_off)
    end
  end

  defp apply_rotation_offset(td, yaw) do
    case param(td, :rotationDegrees) do
      degrees when degrees == 0 ->
        yaw

      degrees ->
        r = yaw + to_radians(degrees)

        cond do
          r > @pi -> r - 2 * @pi
          r <= -@pi -> r + 2 * @pi
          true -> r
        end
    end
  end

  # -- shapes ------------------------------------------------------------------

  # Two arms param00 wide and param02 long, centred, at right angles. Thunder
  # Cross 38786: the 34 m cross (phase 2) is continued by 10 m tiles centred
  # at 23, 35 and 47 m (phases 4, 8, 16), so the sizes are full sizes.
  defp inside_cross?(t, {px, _, pz}, hit_radius) do
    td = t.telegraph_damage
    half_width = param(td, :param00) / 2 + hit_radius
    half_length = param(td, :param02) / 2 + hit_radius
    {cx, _, cz} = t.position
    a = t.yaw + @pi / 2
    {fx, fz} = {:math.cos(a), -:math.sin(a)}
    {dx, dz} = {px - cx, pz - cz}
    along = abs(dx * fx + dz * fz)
    across = abs(-dx * fz + dz * fx)

    (along <= half_length and across <= half_width) or (across <= half_length and along <= half_width)
  end

  # An Ellipsoid listed in `@ellipsoids`: on the ground an ellipse param00 across and param02 along the telegraph's
  # facing (half sizes), the unit's hit radius added to both, within param01 up or down.
  defp ellipsoid?(td), do: Map.get(td, :id) in @ellipsoids

  defp inside_ellipse?(t, {px, py, pz}, hit_radius) do
    td = t.telegraph_damage
    half_width = param(td, :param00) + hit_radius
    half_length = param(td, :param02) + hit_radius
    {cx, cy, cz} = t.position

    if abs(py - cy) >= param(td, :param01) or half_width <= 0 or half_length <= 0 do
      false
    else
      a = t.yaw + @pi / 2
      {fx, fz} = {:math.cos(a), -:math.sin(a)}
      {dx, dz} = {px - cx, pz - cz}
      along = dx * fx + dz * fz
      across = -dx * fz + dz * fx
      :math.pow(along / half_length, 2) + :math.pow(across / half_width, 2) <= 1.0
    end
  end

  # A square of `@feet_on_square`: param00 wide and param02 long (full sizes) round its middle, its near edge part of it
  # and its far edge the next one's. The place along the lane is counted from the caster and rounded to a micrometre,
  # so that all of a lane's squares read the same number for one point. Up and down as every box.
  defp feet_on_square?(td), do: Map.get(td, :id) in @feet_on_square

  defp on_square?(t, {px, py, pz}) do
    td = t.telegraph_damage
    middle = param(td, :zPositionOffset)
    half_length = param(td, :param02) / 2
    {cx, cy, cz} = t.position
    a = t.yaw + @pi / 2
    {fx, fz} = {:math.cos(a), -:math.sin(a)}
    {dx, dz} = {px - cx, pz - cz}
    along = Float.round(middle + dx * fx + dz * fz, 6)
    across = Float.round(abs(-dx * fz + dz * fx), 6)

    abs(py - cy) < param(td, :param01) and across <= param(td, :param00) / 2 and
      along >= middle - half_length and along < middle + half_length
  end

  # param00 wide and param02 long (whole sizes: a square about its middle, a rectangle from its near edge). The height
  # is still param01 up and param01 down, NexusForever's reading: the client draws half of it each way, but the ground
  # it paints does not say how high above it a unit was still hit.
  defp inside_box?(t, shape, {_px, py, _pz} = position, hit_radius) do
    td = t.telegraph_damage
    half_width = param(td, :param00) / 2
    height = param(td, :param01)
    length = param(td, :param02)
    {_tx, ty, _tz} = t.position

    if py >= ty + height or py <= ty - height do
      false
    else
      {back, front} = if shape == @rectangle, do: {0.0, length}, else: {-length / 2, length / 2}

      polygon =
        [{half_width, back}, {half_width, front}, {-half_width, front}, {-half_width, back}]
        |> Enum.map(fn {x, z} -> add(rotate_point({x, 0.0, z}, t.yaw), t.position) end)

      point_inside_polygon?(polygon, position) or
        radius_inside_polygon?(polygon, position, hit_radius)
    end
  end

  defp hit_inside_angle?(t, target, hit_radius, start_radius, telegraph_radius, angle) do
    d = distance(t.position, target)

    cond do
      d - hit_radius > telegraph_radius ->
        false

      d + hit_radius < start_radius ->
        false

      true ->
        angle_radian = normalise_rotation_radians(angle_to(t.position, target) - t.yaw)
        angle_degrees = abs(to_degrees(normalise_rotation_radians(angle_radian)))

        if angle_degrees > angle / 2 do
          edge_hit?(
            t,
            target,
            hit_radius,
            start_radius,
            telegraph_radius,
            angle,
            angle_radian,
            angle_degrees
          )
        else
          true
        end
    end
  end

  # Outside the cone's half-angle: players still hit units whose radius crosses the edge.
  defp edge_hit?(
         t,
         target,
         hit_radius,
         start_radius,
         telegraph_radius,
         angle,
         angle_radian,
         angle_degrees
       ) do
    cond do
      not t.caster_is_player ->
        false

      angle_degrees > angle ->
        false

      true ->
        side = if to_degrees(angle_radian) < 0, do: -1, else: 1
        edge_angle = to_radians(angle / 2 * side) + t.yaw + @pi / 2

        origin =
          if start_radius > 0,
            do: point_for_telegraph(t.position, edge_angle, start_radius),
            else: t.position

        edge = point_for_telegraph(origin, edge_angle, telegraph_radius)
        radius_intersecting_line?(t.position, edge, target, hit_radius)
    end
  end

  # -- maths (NexusForever MathsExtensions / Telegraph helpers) ----------------

  # Ray casting along +x. An edge counts when its ends lie on either side of the point's z, one
  # end on the line counting as below it (the half-open rule): NexusForever's strict test on both
  # ends counts no edge at a corner on the point's z line, so a square turned 45 degrees round a
  # caster facing along an axis (Mending Probes' TelegraphDamage 2312: its corners then lie on the
  # caster's x and z lines) missed every unit due east or west of it on exactly the caster's z.
  defp point_inside_polygon?(polygon, {px, _py, pz}) do
    polygon
    |> Enum.zip(tl(polygon) ++ [hd(polygon)])
    |> Enum.reduce(false, fn {{cx, _, cz}, {nx, _, nz}}, inside ->
      crosses = cz > pz != nz > pz

      if crosses and px < (nx - cx) * (pz - cz) / (nz - cz) + cx,
        do: not inside,
        else: inside
    end)
  end

  defp radius_inside_polygon?(polygon, position, radius) do
    polygon
    |> Enum.zip(tl(polygon) ++ [hd(polygon)])
    |> Enum.any?(fn {a, b} -> radius_intersecting_line?(a, b, position, radius) end)
  end

  defp radius_intersecting_line?(line_start, line_end, {ox, _, oz} = origin, radius) do
    if distance(line_start, origin) < radius or distance(line_end, origin) < radius do
      true
    else
      {sx, _, sz} = line_start
      {ex, _, ez} = line_end
      {cx, cz} = closest_point({sx, sz}, {ex, ez}, {ox, oz})

      point_on_segment?({sx, sz}, {ex, ez}, {cx, cz}) and
        :math.sqrt((cx - ox) * (cx - ox) + (cz - oz) * (cz - oz)) <= radius
    end
  end

  defp closest_point({sx, sz}, {ex, ez}, {ox, oz}) do
    len_sq = (sx - ex) * (sx - ex) + (sz - ez) * (sz - ez)

    if len_sq == 0 do
      {sx, sz}
    else
      dot = ((ox - sx) * (ex - sx) + (oz - sz) * (ez - sz)) / len_sq
      {sx + dot * (ex - sx), sz + dot * (ez - sz)}
    end
  end

  defp point_on_segment?(a, b, p) do
    d1 = dist2d(p, a)
    d2 = dist2d(p, b)
    len = dist2d(a, b)
    d1 + d2 >= len - 0.1 and d1 + d2 <= len + 0.1
  end

  # NexusForever RotatePoint (rotation about Y, then negated).
  defp rotate_point({x, y, z}, rotation) do
    nx = x * :math.cos(rotation) + z * :math.sin(rotation)
    nz = -x * :math.sin(rotation) + z * :math.cos(rotation)
    {-nx, y, -nz}
  end

  # NexusForever GetPointForTelegraph
  @doc false
  def point_for_telegraph({x, y, z}, angle, distance),
    do: {x + :math.cos(angle) * distance, y, z - :math.sin(angle) * distance}

  # NexusForever GetAngle: left positive, forward neutral, right negative.
  @doc false
  def angle_to({ax, _, az}, {bx, _, bz}) do
    angle = :math.atan2(az - bz, bx - ax) - @pi / 2
    if angle < -@pi, do: @pi * 2 + angle, else: angle
  end

  # NexusForever NormaliseRotationRadians (C# % keeps the dividend's sign, as fmod does).
  defp normalise_rotation_radians(radians) do
    r = :math.fmod(radians, 2 * @pi)

    cond do
      r > @pi -> r - 2 * @pi
      r < -@pi -> r + 2 * @pi
      true -> r
    end
  end

  # NexusForever GetDistance is 2D (X/Z).
  @doc false
  def distance({ax, _, az}, {bx, _, bz}), do: dist2d({ax, az}, {bx, bz})

  defp dist2d({ax, az}, {bx, bz}), do: :math.sqrt((ax - bx) * (ax - bx) + (az - bz) * (az - bz))

  defp add({ax, ay, az}, {bx, by, bz}), do: {ax + bx, ay + by, az + bz}
  defp to_radians(degrees), do: degrees * @pi / 180
  defp to_degrees(radians), do: radians * 180 / @pi

  defp shape(td), do: Map.get(td, :damageShapeEnum, 0)

  # TelegraphDamage numeric fields as floats (absent = 0).
  defp param(td, key), do: (Map.get(td, key, 0) || 0) / 1
end
