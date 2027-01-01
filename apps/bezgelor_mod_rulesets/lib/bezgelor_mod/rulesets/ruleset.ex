defmodule BezgelorMod.Rulesets.Ruleset do
  @moduledoc """
  The rulesets, as data: what each is called, what it says of itself, and when it is finished. What the rules do is in
  `BezgelorMod.Rulesets.Rules`.

  `finish_level` is the level at which the rules lift and the run is finished; without one the run goes on.
  `rewards` is the default of its reward list (`BezgelorMod.Rulesets.Rewards.parse/1`); nil has no list. With the
  rulesets in `with` as well, `combined_rewards` come on top.
  """

  @enforce_keys [:id, :name, :summary, :rules]
  defstruct [
    :id,
    :name,
    :summary,
    :rules,
    :finish_level,
    :rewards,
    :combined_rewards,
    with: [],
    reward_keys: "level=what it gives"
  ]

  @type id ::
          :hardcore
          | :slow_and_steady
          | :exhaustion
          | :vagrant
          | :lunatic
          | :trial_of_heroism
          | :boaring_adventure
          | :together_forever
  @type t :: %__MODULE__{
          id: id(),
          name: String.t(),
          summary: String.t(),
          rules: [String.t()],
          finish_level: pos_integer() | nil,
          rewards: String.t() | nil,
          combined_rewards: String.t() | nil,
          with: [id()],
          reward_keys: String.t()
        }

  @ids [
    :hardcore,
    :slow_and_steady,
    :exhaustion,
    :vagrant,
    :lunatic,
    :trial_of_heroism,
    :boaring_adventure,
    :together_forever
  ]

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
  def offer_key(:trial_of_heroism), do: :offer_trial_of_heroism
  def offer_key(:boaring_adventure), do: :offer_boaring_adventure
  def offer_key(:together_forever), do: :offer_together_forever

  @doc "The setting with a ruleset's rewards; only for one that has a list."
  @spec rewards_key(id()) :: atom()
  def rewards_key(:hardcore), do: :rewards_hardcore
  def rewards_key(:slow_and_steady), do: :rewards_slow_and_steady
  def rewards_key(:vagrant), do: :rewards_vagrant
  def rewards_key(:lunatic), do: :rewards_lunatic
  def rewards_key(:trial_of_heroism), do: :rewards_trial_of_heroism
  def rewards_key(:boaring_adventure), do: :rewards_boaring_adventure
  def rewards_key(:together_forever), do: :rewards_together_forever

  @doc "The setting with the rewards for having the rulesets in `with` as well."
  @spec combined_key(id()) :: atom()
  def combined_key(:trial_of_heroism), do: :rewards_trial_combined
  def combined_key(:boaring_adventure), do: :rewards_boaring_combined

  @doc "The names of rulesets in a sentence: `Together Forever, Exhaustion and Slow & Steady`."
  @spec names([id()]) :: String.t()
  def names([]), do: ""
  def names([id]), do: get(id).name

  def names(ids) do
    {first, [last]} = Enum.split(ids, -1)
    Enum.map_join(first, ", ", &get(&1).name) <> " and " <> get(last).name
  end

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

  def get(:trial_of_heroism) do
    %__MODULE__{
      id: :trial_of_heroism,
      name: "Trial of Heroism",
      summary: "Only strong enemies are worth fighting.",
      rules: [
        "A kill gives experience only when the enemy is at least 3 levels above you.",
        "Quests give theirs when they are handed in; what is killed for them follows the same rule.",
        "Places found, matches and kills where an instance changes your level give none."
      ],
      finish_level: 48,
      rewards: "48=title:164",
      with: [:hardcore],
      combined_rewards: "10=item:21539;20=item:30651;30=item:21797;40=item:15861;48=item:21578"
    }
  end

  def get(:boaring_adventure) do
    %__MODULE__{
      id: :boaring_adventure,
      name: "Boaring Adventure",
      summary: "From level 6, experience only from boar-adjacent wildlife.",
      rules: [
        "Up to level 5 everything gives experience. From level 6 only a kill of the right beasts does, and no quest.",
        "Exiles hunt buzzbings, canimids, chompacabras and pumeras. The Dominion hunts cuboars, warpigs, razortails " <>
          "and pumeras."
      ],
      finish_level: 50,
      rewards: "50=item:22123",
      with: [:slow_and_steady, :exhaustion],
      combined_rewards: "50=item:73764"
    }
  end

  def get(:together_forever) do
    %__MODULE__{
      id: :together_forever,
      name: "Together Forever",
      summary: "A fellowship that levels side by side.",
      rules: [
        "A kill gives experience only when every member of the fellowship is near, in the same place and alive.",
        "Quests and everything else give theirs to each. Battlegrounds and arenas are not asked about.",
        "A fellowship is formed while its members are new, is of one faction, and can always group.",
        "Whoever leaves the fellowship leaves the ruleset. The others carry on."
      ],
      finish_level: 50,
      rewards: "10=item:31645;30=item:49503;50=item:77693"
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
