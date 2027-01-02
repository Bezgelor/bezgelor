defmodule BezgelorWorld.Zone.PresentTurret do
  @moduledoc """
  The Proto-Present Turret of the Winterfest toy (Item2 85109): used, it throws five presents.

  ## Evidence

  The item's spell 83470 puts the turret (Creature2 72470) at the chosen point for 60 s, facing as the player does. Its
  activate spell "Present Time!" (83471) has one row, a RavelSignal (29101) to a script of the retail server that the
  client does not have. What that script had to work with is in the client:

    * five spells "Proto-Present Turret Presents 0" to "4" (83472, 83478 to 83481), one second of cast each, whose one
      row that does something puts a Proto-Present of its own kind (72473 to 72477) on the ground for 60 s;
    * each one's base says where: `parameterAEDistance`, 13 to 17 m, and `parameterAEAngle`, -11 to 15 degrees off the
      turret's facing, a different spot for each;
    * each one ends with the same signal (29110) to the turret itself;
    * a present's activate spell is "Pickup Present" (83485), with no row at all.

  ## What the server does

  A use fires the five, one after the other, each when the one before is done; the turret is busy meanwhile. A present
  that is picked up is gone. Zone.Instance asks this module what comes next and casts it.

  **Designed** (docs/design/designed-values.md, "Proto-Present Turret"): all five at one use, in their order.
  """

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store

  @turret 72_470
  @presents [72_473, 72_474, 72_475, 72_476, 72_477]
  @volley [83_472, 83_478, 83_479, 83_480, 83_481]
  # Added to the volley's cast times: how long the turret is busy.
  @slack_ms 500

  @doc "What a used unit is here: the turret, one of its presents, or neither."
  @spec kind(map() | nil) :: :turret | :present | nil
  def kind(%{entity: %{creature_id: @turret}}), do: :turret
  def kind(%{entity: %{creature_id: id}}) when id in @presents, do: :present
  def kind(_creature), do: nil

  @doc "The volley's first spell."
  @spec first() :: pos_integer()
  def first, do: hd(@volley)

  @doc "The spell after `spell4_id` in the volley, nil after the last and for any other spell."
  @spec next(non_neg_integer()) :: pos_integer() | nil
  def next(spell4_id) do
    case Enum.drop_while(@volley, &(&1 != spell4_id)) do
      [_, next | _] -> next
      _ -> nil
    end
  end

  @doc "How long a volley keeps the turret busy (ms)."
  @spec volley_ms() :: pos_integer()
  def volley_ms do
    @volley
    |> Enum.map(fn id ->
      case Store.get(:spells, id) do
        {:ok, spell4} -> Map.get(spell4, :cast_time) || 0
        :error -> 0
      end
    end)
    |> Enum.sum()
    |> Kernel.+(@slack_ms)
  end

  @doc "The turret's cast of `spell4_id`, aimed at that spell's own spot; nil for anything but a turret."
  @spec request(map() | nil, non_neg_integer()) :: map() | nil
  def request(%{entity: %{creature_id: @turret, position: position, rotation: rotation}}, spell4_id) do
    with {:ok, spell4} <- Store.get(:spells, spell4_id),
         {:ok, base} <- Store.get_spell4_base(spell4.base_spell_id) do
      degrees = Map.get(base, :parameterAEAngle) || 0.0
      angle = yaw(rotation) + degrees * :math.pi() / 180 + :math.pi() / 2

      %{
        spell4_id: spell4_id,
        ground_position: Telegraph.point_for_telegraph(position, angle, Map.get(base, :parameterAEDistance) || 0.0),
        place_field_unit: true,
        user_initiated: false
      }
    else
      _ -> nil
    end
  end

  def request(_creature, _spell4_id), do: nil

  defp yaw({yaw, _, _}) when is_number(yaw), do: yaw
  defp yaw(_rotation), do: 0.0
end
