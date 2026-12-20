require "rails_helper"

RSpec.describe DetailText do
  it "reads true and false as Yes and No" do
    expect(described_class.format(true)).to eq("Yes")
    expect(described_class.format(false)).to eq("No")
  end

  it "joins a plain list" do
    expect(described_class.format(["English", "French"])).to eq("English, French")
  end

  it "shows nested values as indented JSON" do
    expect(described_class.format({"min" => 19})).to eq(JSON.pretty_generate({"min" => 19}))
    expect(described_class.format([{"day" => "Mon"}])).to eq(JSON.pretty_generate([{"day" => "Mon"}]))
  end

  it "gives anything else as text" do
    expect(described_class.format(12)).to eq("12")
  end
end
