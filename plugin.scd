// This file contains 4 SynthDefs that apply different tape degradation effects to audio.
// The effects were designed based on the results of real experiments performed on physical tape.
// To hear each effect, follow the instructions in this document!

// First, load the test audio into this buffer.
// This buffer currently contains "Keep Those Teardrops From Falling" by Natalie Bergman.
// You can replace the audio file with anything you'd like!
~buf = Buffer.read(s, "Teardrops.mp3".resolveRelative);

// Next, evaluate this code block containing all the SynthDefs.
(
// MAGNET
// Load tape noise stutter data into a buffer
~csvPath = "noise_stutter_envelope.csv".resolveRelative;
// Read CSV as raw text
~text = File.readAllString(~csvPath);
// Convert text → array of floats
~stutterArray = ~text.split($,).collect(_.asFloat);
// Remove nils/NaNs
~stutterArray = ~stutterArray.reject({ |x| x.isNaN or: x.isNil });
// Normalize 0–1
~min = ~stutterArray.minItem;
~max = ~stutterArray.maxItem;
~range = ~max - ~min;
// Protect against flat arrays
if (~range == 0) {
	~stutterArray = ~stutterArray.collect({ 0.0 });   // just zeros
} {
	~stutterArray = ~stutterArray.collect({ |x| (x - ~min) / ~range });
};
// Load buffer
~stutterBuf = Buffer.loadCollection(s, ~stutterArray);

SynthDef(\magnet, {|out=0, bufnum, intensity=0, minDur=1, maxDur=3, dropoutAmp=0.1, staticLevel=0.2|

	var sig, dropoutFreq, trig, dur, gate, env, static, stutter;

	sig = PlayBuf.ar(numChannels: 2, bufnum: bufnum, loop: 1);

	dropoutFreq = intensity.squared.linlin(0, 1, 0.0, 2.0); // Scale dropout freq to intensity

	trig = Dust.kr(dropoutFreq); // Randomly trigger dropouts
	dur  = TRand.kr(minDur, maxDur, trig); // Pick random dropout duration
	gate = Trig1.kr(trig, dur);

	// Dropout envelope
	env = EnvGen.kr(Env([1, dropoutAmp, dropoutAmp, 1], [0.1, dur, 0.2], \lin), gate: gate);

	// Underlying static
	static = WhiteNoise.ar(staticLevel);
	// Filter according to Python analysis
	static = BPF.ar(static, 8730.3, 8730.3 / 7551.4);
	static = LPF.ar(static, 3500);

	// Load in stutter envelope buffer
	stutter = PlayBuf.kr(numChannels: 1, bufnum: ~stutterBuf, rate: BufRateScale.kr(~stutterBuf) * 0.05, loop: 1);
	// Apply to filtered static
	static = static * (stutter * intensity * 0.6);

	Out.ar(out, (sig * env) + static);
}).add;

// Effects for crinkle/flatiron
// General amplitude loss
~ampLoss = { |sig, intensity, min=0, max=0.5|
	var loss = min + (max - min) * intensity;
	sig * (1 - loss);
};

// General high frequency loss
~hfLoss = { |sig, intensity, baseCut=8000, minCut=1500|
	var cutoff = baseCut - ((baseCut - minCut) * intensity);
	LPF.ar(sig, cutoff);
};

// Amplitude flutter effect
~flutterModulator = {|intensity = 0.5, minRate = 0.3, maxRate = 50, minDepth = 0.05, maxDepth = 1.0, rateScale = 1.0|
	var flutterRate, baseDepth, depthRand, flutterDepth, mod;

	flutterRate = LinLin.kr(intensity, 0, 1, minRate, maxRate) * rateScale; // Scale rate with intensity

	// Scale/randomize depth
	baseDepth  = LinLin.kr(intensity, 0, 1, minDepth, maxDepth);
	depthRand  = TRand.kr(0.0, baseDepth, Dust.kr(flutterRate));
	flutterDepth = (baseDepth * 0.5) + depthRand;

	mod = LFNoise2.kr(flutterRate).range(1 - flutterDepth, 1);
	mod // return mod signal
};

// High frequency stutter for crinkle
~crinkleStutter = { |sig, intensity|
	var hf = HPF.ar(sig, 3000) * (intensity * 0.8);
	Latch.ar(hf, Dust.ar(5 + intensity * 50)) * intensity
};


//CRINKLE
SynthDef(\crinkle, { |out=0, bufnum, intensity=0|
	var sig, stutter, mod;

	sig = PlayBuf.ar(numChannels: 2, bufnum: bufnum, loop: 1);

	// General amplitude loss and high frequency loss
	sig = ~ampLoss.(sig, intensity);
	sig = ~hfLoss.(sig, intensity);

	// Amplitude flutter
	mod = ~flutterModulator.(intensity);

	// Stutters
	stutter = ~crinkleStutter.(sig, intensity);

	Out.ar(out, (sig * mod + stutter));
}).add;

// FLAT IRON
SynthDef(\flatiron, { |out=0, bufnum, intensity=0|

    var sig, normalRate = BufRateScale.kr(bufnum);

    // Event control for pitch dips
    var eventRate = LinLin.kr(intensity, 0, 1, 0, 2);
    var rawTrig = Dust.kr(eventRate);     // Raw requests for events
    var eventActive = LocalIn.kr(1);  // Feedback line so state persists
    var validTrig = rawTrig * (1 - eventActive);
    var which = TIRand.kr(0, 1, validTrig);

	// Pitch dip parameters
    var fastDur = 0.1;
    var dragDown = TRand.kr(2, 7, validTrig);
    var dragUp = TRand.kr(2, 7, validTrig);
    var slowDur = dragDown + dragUp;

	// Set entire event duration based on if it's fast or slow pitch dip
    var eventDur = Select.kr(which, [fastDur, slowDur]);

    // Keep track of how long since validTrig
    var timer = Timer.kr(validTrig);  // resets at each valid trigger
    var eventDone   = (timer >= eventDur);
    var newState = (eventActive + validTrig - eventDone).clip(0, 1);

	var fastEnv, slowEnv, pitchEnv, slowFlutter, fastStutter, stutterDepth;

    // Feed back into LocalIn
    LocalOut.kr(newState);

    // Fast dip env
    fastEnv = EnvGen.kr(Env([1, 0.4, 1], [0.05, 0.07]), gate: validTrig * (1 - which));
    // Slow drag env
    slowEnv = EnvGen.kr(Env([1, 0.95, 1], [dragDown, dragUp]), gate: validTrig * which);

	// Select slow or fast pitch dip randomly
    pitchEnv = Select.kr(which, [fastEnv, slowEnv]);
    pitchEnv = (pitchEnv * eventActive) + (1 - eventActive); // Default to 1 when no event active
	pitchEnv = Select.kr(intensity > 0, [1,pitchEnv]); // disable when intensity = 0

    sig = PlayBuf.ar(1, bufnum, normalRate * pitchEnv, loop: 1);

	// General high freq loss/amp loss
    sig = ~ampLoss.(sig, intensity);
    sig = ~hfLoss.(sig, intensity);

	// Slower amplitude flutter than crinkle
    slowFlutter = ~flutterModulator.(intensity, rateScale: 0.2);
    sig = sig * slowFlutter;

	// Faster stutter on top
    stutterDepth = LinLin.kr(intensity, 0, 1, 0.05, 0.7);
    fastStutter  = LFNoise2.kr(50).range(1 - stutterDepth, 1);
    sig = sig * fastStutter;

    Out.ar(out, sig ! 2);
}).add;

SynthDef(\genloss, { |out=0, bufnum, intensity=0|
    var sig, flutter, flutterRate, flutterDepth, hiss, hissMix;

	// Pitch flutter parameters
    flutterRate  = 4;
    flutterDepth = LinLin.kr(intensity, 0, 1, 0.0, 0.02);
    flutter = 1 + (SinOsc.kr(flutterRate) * flutterDepth);

    sig = PlayBuf.ar(numChannels: 2, bufnum: bufnum, rate: BufRateScale.kr(bufnum) * flutter, loop: 1);

    // Severe amplitude loss
    sig = ~ampLoss.(sig, intensity, max: 0.95, min: 0.05);
    // High-frequency loss
    sig = ~hfLoss.(sig, intensity);

	// Tape hiss
    hiss = WhiteNoise.ar(0.1);
    hiss = HPF.ar(hiss, 1000);
    hissMix = LinLin.kr(intensity, 0, 1, 0.0, 0.3);

    sig = XFade2.ar(sig, hiss, (hissMix * 2) - 1);

    Out.ar(out, sig);
}).add;
)

// Now, evaluate the following line to hear each effect. Intensity will intially default to 0 (no effect).
(
x = Synth(\magnet, // Change the SynthDef name to test different effects: \magnet, \crinkle, \flatiron, and \genloss
	[\bufnum, ~buf.bufnum]);
)

// Set the intensity using these lines.
x.set(\intensity, 0.0); // no effect
x.set(\intensity, 0.3); // low intensity
x.set(\intensity, 0.5); // mid intensity
x.set(\intensity, 1.0); // maximum intensity

// Evaluate this to free the synth and stop the sound
x.free; 