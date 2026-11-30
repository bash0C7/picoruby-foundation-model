reason = FoundationModel._availability_reason
if reason
  puts "Apple Intelligence unavailable: #{reason}"
else
  prompt = "Write a haiku about Ruby."
  puts "Prompt:   #{prompt}"
  puts "Response: #{FoundationModel.generate(prompt)}"

  session = FoundationModel::Session.new(instructions: "Always answer in Japanese, in one short sentence.")
  puts "Turn 1:   #{session.respond("My favorite color is green. Please remember it.")}"
  puts "Turn 2:   #{session.respond("What is my favorite color?")}"
  begin
    session.respond("Write a long story about a robot.", timeout_ms: 100)
  rescue FoundationModel::TimeoutError => e
    puts "Timeout:  #{e.message}"
  end
  puts "Turn 3:   #{session.respond("What is my favorite color?", timeout_ms: 30000)}"
  choice = session.choose("Someone just waved at you.",
                          { "say" => "a short reply", "mood" => ["happy", "sad", "surprised"] }, timeout_ms: 30000)
  puts "Choose:   #{choice}"

  ticks = 0
  done = false
  Task.new do
    until done
      sleep_ms 10
      ticks += 1
    end
  end
  Task.new do
    session.respond("Write two sentences about the sea.", timeout_ms: 30000)
    done = true
  end
  Task.run
  puts "Tasks:    #{ticks > 10 ? 'ran' : 'blocked'} while the model answered (ticks=#{ticks})"

  shared = FoundationModel::Session.new
  answers = []
  ["apple", "banana"].each do |word|
    Task.new do
      answer = begin
        shared.respond("Reply with only the English word #{word}, in lowercase, nothing else.", timeout_ms: 30000)
      rescue FoundationModel::GenerationError => e
        e.class.to_s
      end
      answers << "#{word}=#{answer.strip.downcase}"
    end
  end
  Task.run
  puts "Shared:   #{answers.sort.join(' ')}"
end
