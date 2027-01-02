# Bundled YubiKey touch sounds, in the shape of
# introdus.services.yubikey-touch-detector.sound.sounds
let
  sound = file: description: {
    file = ./${file};
    inherit description;
  };
in
{
  additional-pylons = sound "additional_pylons.ogg" "StarCraft: You must construct additional pylons";
  are-you-the-keymaster = sound "are_you_the_keymaster.ogg" "Ghostbusters: Are you the Keymaster?";
  find-me-when-you-wake-up = sound "find_me_when_you_wake_up.ogg" "Edge of Tomorrow: Find me when you wake up";
  hack-the-planet = sound "hack_the_planet.ogg" "Hackers: Hack the planet!";
  let-me-see-your-identification = sound "let_me_see_your_identification.ogg" "Star Wars: Let me see your identification";
  magic-word = sound "magic_word.ogg" "Jurassic Park: Ah ah ah, you didn't say the magic word";
  need-input = sound "need_input.ogg" "Short Circuit: Need input!";
  only-the-penitent-man = sound "only_the_penitent_man.ogg" "Last Crusade: Only the penitent man will pass";
  sorry-dave = sound "sorry_dave.ogg" "2001: I'm sorry Dave, I'm afraid I can't do that";
  stupidest-combination = sound "stupidest_combination.ogg" "Spaceballs: The stupidest combination I ever heard";
  to-mars = sound "to_mars.ogg" "Total Recall: To Mars";
  too-many-secrets = sound "too_many_secrets.ogg" "Sneakers: Too many secrets";
  what-is-your-name = sound "what_is_your_name.ogg" "Holy Grail: What is your name?";
  who-is-your-daddy = sound "who_is_your_daddy.ogg" "Kindergarten Cop: Who is your daddy, and what does he do?";
  you-shall-not-pass = sound "you_shall_not_pass.ogg" "Fellowship: You shall not pass!";
  your-move-creep = sound "your_move_creep.ogg" "RoboCop: Your move, creep";
  draw-it-again = sound "draw_it_again.ogg" "Ronin: Draw it again";
  johnny-cab = sound "johnny_cab.ogg" "Total Recall: You're in a Johnny Cab";
  kick-the-tree = sound "kick_the_tree.ogg" "Kick the tree";
  mr-dugan = sound "mr_dugan.ogg" "A League of Their Own: Mr. Dugan!";
  garbage-file = sound "garbage_file.ogg" "Hackers: I copied a garbage file";
  leeloo-dallas-multipass = sound "leeloo_dallas_multipass.ogg" "The Fifth Element: Leeloo Dallas multipass";
  aziz-light = sound "aziz_light.ogg" "The Fifth Element: Aziz, light!";
  we-got-20-seconds = sound "we_got_20_seconds.ogg" "The Fifth Element: We got 20 seconds";
  come-on-do-it-now = sound "come_on_do_it_now.ogg" "Predator: Come on, do it now!";
  im-waiting = sound "im_waiting.ogg" "The Princess Bride: I'm waiting!";
  talk-to-me-goose = sound "talk_to_me_goose.ogg" "Top Gun: All right, talk to me, Goose";
}
