defmodule BezgelorMod.Rulesets.Ruleset do
  @moduledoc """
  The rulesets, as data: what each is called, what it says of itself, and when it is finished. What the rules do is in
  `BezgelorMod.Rulesets.Rules`.

  `finish_level` is the level at which the rules lift and the run is finished; without one the run goes on.
  `rewards` is the default of its reward list (`BezgelorMod.Rulesets.Rewards.parse/1`); nil has no list.
  """

  @enforce_keys [:id, :name, :summary, :rules]
  defstruct [
    :id,
    :name,
    :summary,
    :rules,
    :finish_level,
    :rewards,
    reward_keys: "level=what it gives"
  ]

  @type id :: :hardcore | :slow_and_steady | :exhaustion | :vagrant | :lunatic
  @type t :: %__MODULE__{
          id: id(),
          name: String.t(),
          summary: String.t(),
          rules: [String.t()],
          finish_level: pos_integer() | nil,
          rewards: String.t() | nil,
          reward_keys: String.t()
        }

  @ids [:hardcore, :slow_and_steady, :exhaustion, :vagrant, :lunatic]

  @doc "Every ruleset, in the order they are listed."
  @spec all() :: [t()]
  def all, do: Enum.map(@ids, &get/1)

  @spec ids() :: [id()]
  def ids, do: @ids

  @doc "The setting that offers a ruleset to new characters."
  @spec offer_key(id()) :: atom()
  def offer_key(:hardcore), do: :offer_hardcore
  def offer_key(:slow_and_steady), do: :offer_slow_and_steady
  def offer_key(:exhaustion), do: :offer_exhaustion
  def offer_key(:vagrant), do: :offer_vagrant
  def offer_key(:lunatic), do: :offer_lunatic

  @doc "The setting with a ruleset's rewards; only for one that has a list."
  @spec rewards_key(id()) :: atom()
  def rewards_key(:hardcore), do: :rewards_hardcore
  def rewards_key(:slow_and_steady), do: :rewards_slow_and_steady
  def rewards_key(:vagrant), do: :rewards_vagrant
  def rewards_key(:lunatic), do: :rewards_lunatic

  @spec get(id()) :: t()
  def get(:hardcore) do
    %__MODULE__{
      id: :hardcore,
      name: "Hardcore",
      summary: "One life.",
      rules: [
        "The first death ends it. The character plays on as a normal one and keeps everything.",
        "Deaths in battlegrounds, arenas and duels, to another player, by Stuck or by a Game Master do not count.",
        "Trading, grouping and mail with valuables only with other Hardcore characters close to your level.",
        "No auction house, no commodities exchange, no group finder.",
        "It goes on at level 50."
      ],
      rewards: "10=item:29208;20=item:41244;30=item:31379;40=item:53847;50=title:78,item:77729"
    }
  end

  def get(:slow_and_steady) do
    %__MODULE__{
      id: :slow_and_steady,
      name: "Slow & Steady",
      summary: "Less experience from kills, and a death costs some.",
      rules: [
        "A kill gives a share of its experience. Quests and everything else give all of theirs.",
        "A death costs a share of the experience the level takes, never a level. The bar shows it at the next login.",
        "Deaths to other players, in battlegrounds and arenas, by Stuck or by a Game Master cost nothing."
      ],
      finish_level: 50,
      rewards: "10=item:30575;20=item:15218;30=item:90471;40=item:53790;50=title:178,item:53788"
    }
  end

  def get(:exhaustion) do
    %__MODULE__{
      id: :exhaustion,
      name: "Exhaustion",
      summary: "No rested experience.",
      rules: [
        "No rested experience builds up, offline, at home or from an item, and none is used."
      ],
      finish_level: 50
    }
  end

  def get(:vagrant) do
    %__MODULE__{
      id: :vagrant,
      name: "Vagrant",
      summary: "Grey and white gear only, and no runes.",
      rules: [
        "Only grey and white gear without runes can be put on, and no runes can be installed.",
        "Bags, costumes and gathering tools are free. What the character started with may stay on until it is replaced."
      ],
      finish_level: 50,
      rewards: "50=title:50,item:22123"
    }
  end

  def get(:lunatic) do
    %__MODULE__{
      id: :lunatic,
      name: "Lunatic",
      summary: "No experience at all.",
      rules: [
        "The character gains no experience and stays at level 1.",
        "Milestones take the place of levels, and count from the day it starts."
      ],
      rewards: "quests=item:73764;zones=title:369;reputation=item:50355",
      reward_keys: "quests, zones or reputation=what it gives"
    }
  end

  @doc "The ruleset of a stored id (\"hardcore\"), or nil when this version has none of that name."
  @spec from_string(String.t()) :: id() | nil
  def from_string(text), do: Enum.find(@ids, &(Atom.to_string(&1) == text))

  @doc """
  The ruleset a player means by the words typed: capitals, signs and the word "and" make no difference, and the first
  word of a longer name is enough (`slow`, `Slow & Steady`, `slow and steady`).
  """
  @spec named([String.t()]) :: {:ok, t()} | :error
  def named(words) do
    typed = key(words)

    case Enum.find(all(), fn r -> typed != "" and typed in [key([r.name]), first_word(r.name)] end) do
      nil -> :error
      ruleset -> {:ok, ruleset}
    end
  end

  defp key(words) do
    words
    |> Enum.join(" ")
    |> String.downcase()
    |> String.replace(~r/[^a-z]+/, " ")
    |> String.split()
    |> Enum.reject(&(&1 == "and"))
    |> Enum.join()
  end

  defp first_word(name), do: name |> String.split() |> hd() |> String.downcase()
end
