defmodule BezgelorDb.Schema.MailAttachment do
  @moduledoc """
  An item attached to a mail (NexusForever `character_mail_attachment`), stored
  as a snapshot of the inventory row it came from (or of a new item for system
  mail). `index` is the place in the mail's list the client names the attachment by
  (`nServerIndex`); taking an attachment deletes its row and moves the later ones up one
  (the client's list closes the gap too).
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias BezgelorDb.Schema.Mail

  @type t :: %__MODULE__{}

  schema "character_mail_attachments" do
    belongs_to :mail, Mail
    field :index, :integer
    field :item_id, :integer
    field :quantity, :integer, default: 1
    field :max_stack, :integer, default: 1
    field :durability, :integer, default: 100
    field :max_durability, :integer, default: 100
    field :bound, :boolean, default: false
    field :charges, :integer
    field :random_seed, :integer
    field :enchant_id, :integer
    field :gem_ids, {:array, :integer}, default: []
    field :circuit, :map
    field :runes, :map
    field :imbuement_progress, :integer, default: 0

    # The copy's own level, quality and Prime tier (BezgelorData.ScaledItems); nil: its Item2 row's
    field :item_level, :integer
    field :item_quality, :integer
    field :prime_tier, :integer

    # The character that crafted it, as in `inventory_items`
    field :crafted_by, :integer
  end

  @doc false
  def changeset(attachment, attrs) do
    attachment
    |> cast(attrs, [
      :mail_id,
      :index,
      :item_id,
      :quantity,
      :max_stack,
      :durability,
      :max_durability,
      :bound,
      :charges,
      :random_seed,
      :enchant_id,
      :gem_ids,
      :circuit,
      :runes,
      :imbuement_progress,
      :item_level,
      :item_quality,
      :prime_tier,
      :crafted_by
    ])
    |> validate_required([:index, :item_id])
    |> validate_number(:quantity, greater_than: 0)
    |> unique_constraint([:mail_id, :index])
  end
end
