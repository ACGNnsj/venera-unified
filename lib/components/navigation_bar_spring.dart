import 'dart:math' as math;

import 'package:flutter/physics.dart';

// ①b 画框药丸指示器常量：照抄 miuix VeneraDockedNavBar.kt。
//
// - base 78dp（:84）、拉伸 +26dp（:96）、药丸高 38 / 圆角 19（:126/:129）、
//   阴影 3dp（:127）、描边 0.8dp（:140）、纵向偏移 8dp（:124）、
//   两侧内距 8dp（:80）。
// - 中心位移 spring：dampingRatio 0.76 + StiffnessMediumLow（:111-114）；
//   拉伸两段：先 StiffnessHigh + NoBouncy 撑开（:97），再
//   StiffnessMediumLow + 0.72 回弹（:102）；选中出字 12sp（:197）。
// Compose stiffness 名换算成值：StiffnessHigh = 10000、StiffnessMedium = 1700、
// StiffnessMediumLow = 400；damping 由 [springDamping] 从 ratio 反推。
const dockedPillBaseWidth = 78.0;

const dockedPillStretch = 26.0;

const dockedPillHeight = 38.0;

const dockedPillRadius = 19.0;

const dockedPillTopOffset = 8.0;

const dockedPillSidePadding = 8.0;

/// 从 Compose 的 dampingRatio 反推 Flutter [SpringDescription] 的 damping。
///
/// Compose 与 Flutter 都用 mass = 1 的欠阻尼弹簧：
/// damping = ratio * 2 * sqrt(stiffness)。
double springDamping(double stiffness, double ratio) =>
    ratio * 2 * math.sqrt(stiffness);

/// 药丸中心横向位移的弹簧（miuix :111-114：0.76 + MediumLow）。
SpringDescription get dockedPillCenterSpring => SpringDescription(
  mass: 1,
  stiffness: 400,
  damping: springDamping(400, 0.76),
);

/// 拉伸前半程：高速撑开（miuix :97：High + NoBouncy）。
SpringDescription get dockedPillStretchUpSpring => SpringDescription(
  mass: 1,
  stiffness: 10000,
  damping: springDamping(10000, 1),
);

/// 拉伸后半程：平滑回弹（miuix :102：MediumLow + 0.72）。
SpringDescription get dockedPillStretchDownSpring => SpringDescription(
  mass: 1,
  stiffness: 400,
  damping: springDamping(400, 0.72),
);
