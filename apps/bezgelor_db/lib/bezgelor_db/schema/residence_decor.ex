defmodule BezgelorDb.Schema.ResidenceDecor do
  @moduledoc """
  A decor item a residence owns (NexusForever `ResidenceDecor`). The row id is
  the decor id. Crated decor has `decor_type` 0 (`DecorType.Crate`), a zero
  position and scale and plot index 0x7FFFFFFF; placed decor has its type
  (2 hook, 3 wallpaper, 4 free place, 6 landscape, 8 mannequin), its position,
  rotation quaternion, scale, plot, parent decor and colour shift. An interior
  option (wallpaper) has its slot (`hook_index`) and its room (`zone_id`).

  A mannequin also has its pose (HousingMannequinPose 1..3) and the costume it
  wears: the visibility mask, and the Item2 id and packed dyes of the seven
  costume slots in order. The four are null for every other decor.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @type t :: %__MODULE__{}

  schema "residence_decor" do
    belongs_to(:residence, BezgelorDb.Schema.Residence)
    field(:decor_info_id, :integer)
    field(:decor_type, :integer, default: 0)
    field(:plot_index, :integer, default: 2_147_483_647)
    field(:hook_index, :integer, default: 0)
    field(:zone_id, :integer, default: 0)
    field(:scale, :float, default: 0.0)
    field(:x, :float, default: 0.0)
    field(:y, :float, default: 0.0)
    field(:z, :float, default: 0.0)
    field(:qx, :float, default: 0.0)
    field(:qy, :float, default: 0.0)
    field(:qz, :float, default: 0.0)
    field(:qw, :float, default: 1.0)
    field(:decor_parent_id, :integer, default: 0)
    field(:colour_shift_id, :integer, default: 0)
    field(:mannequin_pose, :integer)
    field(:mannequin_mask, :integer)
    field(:mannequin_items, {:array, :integer})
    field(:mannequin_dyes, {:array, :integer})

    timestamps(type: :utc_datetime)
  end

  @fields ~w(residence_id decor_info_id decor_type plot_index hook_index zone_id scale x y z qx qy qz qw decor_parent_id
             colour_shift_id mannequin_pose mannequin_mask mannequin_items mannequin_dyes)a

  @doc "The columns a decor update may change."
  def fields, do: @fields

  def changeset(decor, attrs) do
    decor
    |> cast(attrs, @fields)
    |> validate_required([:residence_id, :decor_info_id])
    |> foreign_key_constraint(:residence_id)
  end
end
