defmodule BezgelorDb.Schema.Character do
  @moduledoc """
  Database schema for player characters.

  ## Overview

  Characters are the playable entities in the game world. Each account
  can have multiple characters. Characters store persistent state like
  level, position, and various progression data.

  ## Fields

  ### Identity
  - `name` - Unique character name (3-29 characters)
  - `sex` - Character sex (0 = male, 1 = female)
  - `race` - Race ID (Human, Aurin, etc.)
  - `class` - Class ID (Warrior, Esper, etc.)
  - `faction_id` - Faction (Exile or Dominion)

  ### Progression
  - `level` - Current level (1-50)
  - `total_xp` - Total experience points earned
  - `rest_bonus_xp` - Rested XP bonus

  ### Position
  - `location_x/y/z` - World coordinates
  - `rotation_x/y/z` - Character facing
  - `world_id` - Current world/continent
  - `world_zone_id` - Current zone within world

  ## Associations

  - `belongs_to :account` - The owning account
  """

  use Ecto.Schema
  import Ecto.Changeset

  alias BezgelorDb.Schema.{Account, CharacterAppearance, Realm}

  @type t :: %__MODULE__{
          id: integer() | nil,
          account_id: integer() | nil,
          account: Account.t() | Ecto.Association.NotLoaded.t() | nil,
          realm_id: integer() | nil,
          realm: Realm.t() | Ecto.Association.NotLoaded.t() | nil,
          name: String.t() | nil,
          sex: integer() | nil,
          race: integer() | nil,
          class: integer() | nil,
          level: integer(),
          faction_id: integer() | nil,
          location_x: float(),
          location_y: float(),
          location_z: float(),
          rotation_x: float(),
          rotation_y: float(),
          rotation_z: float(),
          world_id: integer() | nil,
          world_zone_id: integer() | nil,
          title: integer(),
          active_path: integer(),
          active_costume_index: integer(),
          active_spec: integer(),
          innate_index: integer(),
          total_xp: integer(),
          rest_bonus_xp: integer(),
          time_played_total: integer(),
          time_played_level: integer(),
          flags: integer(),
          gear_mask: integer(),
          bind_point_id: integer(),
          bank_slots_bought: integer(),
          recall_ready_at: DateTime.t() | nil,
          wake_here_ready_at: DateTime.t() | nil,
          rental_mount_spell: integer() | nil,
          rental_mount_until: DateTime.t() | nil,
          stuck_ready_at: DateTime.t() | nil,
          last_online: DateTime.t() | nil,
          deleted_at: DateTime.t() | nil,
          original_name: String.t() | nil,
          appearance: CharacterAppearance.t() | Ecto.Association.NotLoaded.t() | nil,
          inserted_at: DateTime.t() | nil,
          updated_at: DateTime.t() | nil
        }

  schema "characters" do
    belongs_to :account, Account
    belongs_to :realm, Realm
    has_one :appearance, CharacterAppearance

    field :name, :string
    field :sex, :integer
    field :race, :integer
    field :class, :integer
    field :level, :integer, default: 1
    field :faction_id, :integer

    # Position
    field :location_x, :float, default: 0.0
    field :location_y, :float, default: 0.0
    field :location_z, :float, default: 0.0
    field :rotation_x, :float, default: 0.0
    field :rotation_y, :float, default: 0.0
    field :rotation_z, :float, default: 0.0
    field :world_id, :integer
    field :world_zone_id, :integer

    # State
    field :title, :integer, default: 0
    field :active_path, :integer, default: 0
    # When the active path was last changed (path change cooldown).
    field :path_activated_at, :utc_datetime
    field :active_costume_index, :integer, default: -1
    field :active_spec, :integer, default: 0
    field :innate_index, :integer, default: 0
    field :total_xp, :integer, default: 0
    field :rest_bonus_xp, :integer, default: 0
    field :time_played_total, :integer, default: 0
    field :time_played_level, :integer, default: 0
    field :flags, :integer, default: 0
    # Gear visibility bitmask: set bit = visible, clear bit = hidden
    # All bits set = all visible (default), 0 = all hidden
    # Stored as -1 (signed) which equals 0xFFFFFFFF (unsigned) in two's complement
    field :gear_mask, :integer, default: -1

    # Services (BezgelorWorld.Bank, BezgelorWorld.Recall): the BindPoint.tbl row the
    # character is bound to (0 = none), the ExtraBankSlots entitlement bought, and
    # when the Recall cooldown ends.
    field :bind_point_id, :integer, default: 0
    field :bank_slots_bought, :integer, default: 0
    field :recall_ready_at, :utc_datetime
    # When the death dialog's Wake Here cooldown ends (BezgelorWorld.Death).
    field :wake_here_ready_at, :utc_datetime
    # A Provisionary mount licence as an older release keeps it: its spell and when it ends. Written and read by
    # BezgelorDb.CharacterBuffs alone, so that a server can go back a release.
    field :rental_mount_spell, :integer
    field :rental_mount_until, :utc_datetime
    # When the Stuck window's free death cooldown ends (BezgelorWorld.Recall).
    field :stuck_ready_at, :utc_datetime
    # The key set the character uses (ClientSetInputKeySet, InputSets: 0-2 the client's
    # defaults, 3 the account's, 4 the character's); ServerPlayerCreate sends it (bez-wk8o).
    field :input_key_set, :integer, default: 0

    # The guild shown on the nameplate (NexusForever character.guildAffiliation;
    # BezgelorWorld.Guild.Manager)
    field :guild_affiliation, :integer

    # Timestamps
    field :last_online, :utc_datetime
    field :deleted_at, :utc_datetime
    field :original_name, :string

    # Primal Matrix nodes bought, PrimalMatrixNode id => times (BezgelorData.PrimalMatrix).
    # Written by BezgelorDb.Characters.save_primal_matrix/3 alone.
    field :primal_matrix, :map, default: %{}

    timestamps(type: :utc_datetime)
  end

  @required_fields ~w(account_id realm_id name sex race class faction_id world_id world_zone_id)a
  @optional_fields ~w(level location_x location_y location_z rotation_x rotation_y rotation_z
                      title active_path path_activated_at active_costume_index active_spec innate_index
                      total_xp rest_bonus_xp time_played_total time_played_level flags gear_mask
                      bind_point_id bank_slots_bought recall_ready_at wake_here_ready_at stuck_ready_at guild_affiliation last_online deleted_at original_name)a

  def name_length_range, do: 3..29

  @doc """
  Build a changeset for creating or updating a character.
  """
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(character, attrs) do
    character
    |> cast(attrs, @required_fields ++ @optional_fields)
    |> validate_required(@required_fields)
    |> validate_length(:name, min: name_length_range().first, max: name_length_range().last)
    |> foreign_key_constraint(:account_id)
    |> foreign_key_constraint(:realm_id)
    |> unique_constraint(:name)
  end

  @doc """
  Changeset for updating character position.
  """
  @spec position_changeset(t(), map()) :: Ecto.Changeset.t()
  def position_changeset(character, attrs) do
    character
    |> cast(attrs, [:location_x, :location_y, :location_z,
                    :rotation_x, :rotation_y, :rotation_z,
                    :world_id, :world_zone_id])
  end

  @doc """
  Changeset for soft-deleting a character.
  """
  @spec delete_changeset(t()) :: Ecto.Changeset.t()
  def delete_changeset(character) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    character
    |> change(deleted_at: now, original_name: character.name)
  end
end
