import 'package:get/get.dart';

/// The app's main sections, so any screen can switch to another (a groove opens in the sequencer).
class Nav {
  Nav._();

  static const library = 0;
  static const grooves = 1;
  static const sequencer = 2;
  static const stems = 3;
  static const studio = 4;
  static const practice = 5;
  static const account = 6;
  static const recorder = 7;
  static const live = 8;
  static const kit = 9;
  static const breaker = 10;
  static const keys = 11;
  static const recordStudio = 20; // multitrack Record Studio
  static const music = 21; // music player

  static final RxInt tab = sequencer.obs;

  static void go(int i) => tab.value = i;
}
