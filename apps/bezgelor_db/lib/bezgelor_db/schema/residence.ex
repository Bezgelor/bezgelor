defmodule BezgelorDb.Schema.Residence do
  @moduledoc """
  A character's residence (NexusForever `ResidenceModel`): its property, name,
  privacy level, remodel choices, flags and neighbour splits. Plots, decor and
  neighbours are separate rows (`ResidencePlot`, `ResidenceDecor`,
  `ResidenceNeighbour`).

  `privacy_level` is NexusForever's `ResidencePrivacyLevel`: 0 public,
  1 neighbours only, 2 roommates only, 3 private.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @type t :: %__MODULE__{}

  schema "residences" do
    belongs_to(:owner, BezgelorDb.Schema.Character)
    field(:guild_owner_id, :integer)
    field(:property_info_id, :integer, default: 35)
    field(:name, :string, default: "")
    field(:privacy_level, :integer, default: 0)
    field(:wallpaper_id, :integer, default: 0)
    field(:roof_decor_info_id, :integer, default: 0)
    field(:entryway_decor_info_id, :integer, default: 0)
    field(:door_decor_info_id, :integer, default: 0)
    field(:ground_wallpaper_id, :integer, default: 0)
    field(:music_id, :integer, default: 0)
    field(:sky_wallpaper_id, :integer, default: 0)
    field(:flags, :integer, default: 0)
    field(:resource_sharing, :integer, default: 0)
    field(:garden_sharing, :integer, default: 0)
    # Sown garden ground: "plot:slot" => [plant id, sown at (unix s)]. And what a plug's script keeps: "plot:name" => its own.
    field(:garden, :map)
    # The remodel options bought, kept to switch back to for free: HousingWallpaperInfo ids
    # (exterior walls, sky, music, ground, interior wallpaper) and HousingDecorInfo ids (roof,
    # entryway, door).
    field(:unlocked_wallpapers, {:array, :integer}, default: [])
    field(:unlocked_decor, {:array, :integer}, default: [])
    # The different plugs the owner has placed (HousingPlugItem ids), each once: what achievements count.
    field(:placed_plugs, {:array, :integer}, default: [])

    has_many(:plots, BezgelorDb.Schema.ResidencePlot, preload_order: [asc: :index])
    has_many(:decor, BezgelorDb.Schema.ResidenceDecor, preload_order: [asc: :id])
    has_many(:neighbours, BezgelorDb.Schema.ResidenceNeighbour)

    timestamps(type: :utc_datetime)
  end

  @fields ~w(owner_id guild_owner_id property_info_id name privacy_level wallpaper_id roof_decor_info_id
             entryway_decor_info_id door_decor_info_id ground_wallpaper_id music_id sky_wallpaper_id flags
             resource_sharing garden_sharing garden unlocked_wallpapers unlocked_decor placed_plugs)a

  @doc "The columns a residence update may change."
  def fields, do: @fields

  def changeset(residence, attrs) do
    residence
    |> cast(attrs, @fields)
    |> validate_required([:property_info_id])
    |> validate_length(:name, max: 255)
    |> validate_inclusion(:privacy_level, 0..3)
    |> unique_constraint(:owner_id)
    |> foreign_key_constraint(:owner_id)
  end
end
