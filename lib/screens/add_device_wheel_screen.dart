// import 'dart:math' as math;
// import 'package:flutter/material.dart';
//
// import 'device_pairing_screen.dart';
//
// // ============================================================
// // DEVICE TYPE MODEL + DATA
// // ============================================================
//
// class DeviceTypeOption {
//   final String key;
//   final String title;
//   final String subtitle;
//   final IconData icon;
//   final List<Color> gradient;
//
//   const DeviceTypeOption({
//     required this.key,
//     required this.title,
//     required this.subtitle,
//     required this.icon,
//     required this.gradient,
//   });
// }
//
// // Order matters: index 0 = top, 1 = right, 2 = bottom, 3 = left
// // (matches the reference design's quadrant layout).
// const List<DeviceTypeOption> kDeviceTypes = [
//   DeviceTypeOption(
//     key: "smart_lock",
//     title: "Smart Lock",
//     subtitle: "Add Security Locks",
//     icon: Icons.lock_outline,
//     gradient: [Color(0xFF6D5DF6), Color(0xFF8B5CF6)],
//   ),
//   DeviceTypeOption(
//     key: "video_door_phone",
//     title: "Video Door Phone",
//     subtitle: "Add Door Phones\n& Intercoms",
//     icon: Icons.videocam_outlined,
//     gradient: [Color(0xFF14B8A6), Color(0xFF0D9488)],
//   ),
//   DeviceTypeOption(
//     key: "sensors",
//     title: "Sensors",
//     subtitle: "Add Door, Motion,\nSmoke & More",
//     icon: Icons.sensors_rounded,
//     gradient: [Color(0xFF22C55E), Color(0xFF16A34A)],
//   ),
//   DeviceTypeOption(
//     key: "cameras",
//     title: "Cameras",
//     subtitle: "Add IP Cameras\n& Wi-Fi Cameras",
//     icon: Icons.videocam_rounded,
//     gradient: [Color(0xFFFB923C), Color(0xFFF97316)],
//   ),
// ];
//
// const kWheelIndigo = Color(0xFF6D5DF6);
//
// // ============================================================
// // SCREEN
// // ============================================================
//
// class AddDeviceWheelScreen extends StatefulWidget {
//   /// Called once the user rotates-and-releases (or taps) a segment.
//   /// If left null, the screen just pops itself with the selected
//   /// [DeviceTypeOption.key] as the result — wire this up to your own
//   /// navigation (e.g. push to DevicePairingScreen) as needed.
//   final ValueChanged<DeviceTypeOption>? onSelected;
//
//   const AddDeviceWheelScreen({super.key, this.onSelected});
//
//   @override
//   State<AddDeviceWheelScreen> createState() => _AddDeviceWheelScreenState();
// }
//
// class _AddDeviceWheelScreenState extends State<AddDeviceWheelScreen>
//     with SingleTickerProviderStateMixin {
//   double _rotation = 0; // current wheel rotation, radians
//   double? _lastTouchAngle;
//
//   late final AnimationController _snapController;
//   Animation<double>? _snapAnimation;
//
//   static const _sweep = math.pi / 2; // 90° per quadrant
//   // Segment i's un-rotated center angle: 0=top(-90°),1=right(0°),2=bottom(90°),3=left(180°)
//   static const _baseCenterAngles = [-math.pi / 2, 0.0, math.pi / 2, math.pi];
//
//   @override
//   void initState() {
//     super.initState();
//     _snapController = AnimationController(
//       vsync: this,
//       duration: const Duration(milliseconds: 260),
//     )..addListener(() {
//       if (_snapAnimation != null) {
//         setState(() => _rotation = _snapAnimation!.value);
//       }
//     });
//   }
//
//   @override
//   void dispose() {
//     _snapController.dispose();
//     super.dispose();
//   }
//
//   // -------------------- gesture handling --------------------
//
//   void _onPanStart(DragStartDetails details, Offset center) {
//     _snapController.stop();
//     _lastTouchAngle = math.atan2(
//       details.localPosition.dy - center.dy,
//       details.localPosition.dx - center.dx,
//     );
//   }
//
//   void _onPanUpdate(DragUpdateDetails details, Offset center) {
//     final angleNow = math.atan2(
//       details.localPosition.dy - center.dy,
//       details.localPosition.dx - center.dx,
//     );
//     if (_lastTouchAngle != null) {
//       var delta = angleNow - _lastTouchAngle!;
//       // normalize to avoid a big jump when crossing the -pi/pi seam
//       if (delta > math.pi) delta -= 2 * math.pi;
//       if (delta < -math.pi) delta += 2 * math.pi;
//       setState(() => _rotation += delta);
//     }
//     _lastTouchAngle = angleNow;
//   }
//
//   void _onPanEnd(DragEndDetails details) {
//     _lastTouchAngle = null;
//     final index = _segmentIndexAtTop();
//     _confirmSelection(index);
//   }
//
//   int _segmentIndexAtTop() {
//     // The angle (in the wheel's own un-rotated frame) currently pointing
//     // at the top marker is (-pi/2 - rotation). Find the closest segment.
//     final target = _normalize(-math.pi / 2 - _rotation);
//     var best = 0;
//     var bestDiff = double.infinity;
//     for (var i = 0; i < _baseCenterAngles.length; i++) {
//       final diff = _angleDiff(target, _baseCenterAngles[i]);
//       if (diff < bestDiff) {
//         bestDiff = diff;
//         best = i;
//       }
//     }
//     return best;
//   }
//
//   double _rotationToBringToTop(int index) {
//     // rotation such that baseCenterAngles[index] + rotation == -pi/2
//     return -math.pi / 2 - _baseCenterAngles[index];
//   }
//
//   double _normalize(double a) {
//     while (a > math.pi) {
//       a -= 2 * math.pi;
//     }
//     while (a < -math.pi) {
//       a += 2 * math.pi;
//     }
//     return a;
//   }
//
//   double _angleDiff(double a, double b) {
//     var d = (a - b).abs();
//     if (d > math.pi) d = 2 * math.pi - d;
//     return d;
//   }
//
//   // Shared by both the "rotate & release" flow and a direct tap on a
//   // segment: snaps the wheel, fires the optional onSelected callback,
//   // then — once the snap animation finishes — pops this screen with
//   // the chosen DeviceTypeOption as the result. That's what makes
//   // "tap ANYTHING on the wheel" immediately hand you off to whatever
//   // screen the caller pushes next (e.g. the BLE pairing screen).
//   bool _selectionInProgress = false;
//   void _confirmSelection(int index) {
//     if (_selectionInProgress) return;
//     _selectionInProgress = true;
//     debugPrint('[WHEEL] _confirmSelection CALLED index=$index, onSelected==null? ${widget.onSelected == null}');
//     _snapController.stop();
//     final target = _rotationToBringToTop(index);
//     _snapAnimation = Tween<double>(begin: _rotation, end: target).animate(
//         CurvedAnimation(parent: _snapController, curve: Curves.easeOutBack));
//     _snapController.forward(from: 0);
//
//     HapticFeedbackHelper.lightTap();
//     final type = kDeviceTypes[index];
//
//     Future.delayed(_snapController.duration!, () {
//       if (!mounted) return;
//       if (widget.onSelected != null) {
//         widget.onSelected!(type);
//       } else {
//         Navigator.pushReplacement(
//           context,
//           MaterialPageRoute(
//             builder: (_) => DevicePairingScreen(homeId: homeId),
//           ),
//         );
//       }
//     });
//   }
//
//   void _selectDirectly(int index) => _confirmSelection(index);
//
//   /// Tapping ANYWHERE inside the wheel (not just on a label) figures out
//   /// which quadrant was tapped, from the tap's angle relative to the
//   /// wheel's center, and selects it.
//   void _handleWheelTap(Offset localPosition, Offset center) {
//     final angle = _normalize(
//       math.atan2(
//         localPosition.dy - center.dy,
//         localPosition.dx - center.dx,
//       ) -
//           _rotation,
//     );
//     var best = 0;
//     var bestDiff = double.infinity;
//     for (var i = 0; i < _baseCenterAngles.length; i++) {
//       final diff = _angleDiff(angle, _baseCenterAngles[i]);
//       if (diff < bestDiff) {
//         bestDiff = diff;
//         best = i;
//       }
//     }
//     _confirmSelection(best);
//   }
//
//   // -------------------- build --------------------
//
//   @override
//   Widget build(BuildContext context) {
//     return Scaffold(
//       backgroundColor: const Color(0xFFF3F2FB),
//       body: SafeArea(
//         child: Column(
//           children: [
//             // ---------------- top bar ----------------
//             Padding(
//               padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
//               child: Row(
//                 mainAxisAlignment: MainAxisAlignment.spaceBetween,
//                 children: [
//                   _RoundIconButton(
//                     icon: Icons.chevron_left_rounded,
//                     onTap: () => Navigator.maybePop(context),
//                   ),
//                   _RoundIconButton(
//                     icon: Icons.close_rounded,
//                     onTap: () => Navigator.maybePop(context),
//                   ),
//                 ],
//               ),
//             ),
//
//             const SizedBox(height: 6),
//
//             // ---------------- title + subtitle ----------------
//             const Text(
//               "Add Device",
//               style: TextStyle(
//                 fontSize: 24,
//                 fontWeight: FontWeight.bold,
//                 color: Color(0xFF1B1D29),
//               ),
//             ),
//             const SizedBox(height: 8),
//             Padding(
//               padding: const EdgeInsets.symmetric(horizontal: 44),
//               child: Text(
//                 "Rotate the wheel to choose\nthe type of device you want to add",
//                 textAlign: TextAlign.center,
//                 style: TextStyle(
//                   color: Colors.grey.shade600,
//                   fontSize: 13,
//                   height: 1.4,
//                 ),
//               ),
//             ),
//
//             // ---------------- wheel ----------------
//             Expanded(
//               child: LayoutBuilder(
//                 builder: (context, constraints) {
//                   final wheelSize = math.min(
//                     constraints.maxWidth - 40,
//                     constraints.maxHeight - 20,
//                   );
//                   return Center(
//                     child: SizedBox(
//                       width: wheelSize,
//                       height: wheelSize,
//                       child: Builder(builder: (context) {
//                         final center = Offset(wheelSize / 2, wheelSize / 2);
//                         return GestureDetector(
//                           onPanStart: (d) => _onPanStart(d, center),
//                           onPanUpdate: (d) => _onPanUpdate(d, center),
//                           onPanEnd: _onPanEnd,
//                           onTapUp: (d) => _handleWheelTap(d.localPosition, center),
//                           child: Stack(
//                             alignment: Alignment.center,
//                             children: [
//                               // painted quadrants
//                               CustomPaint(
//                                 size: Size(wheelSize, wheelSize),
//                                 painter: _WheelPainter(rotation: _rotation),
//                               ),
//
//                               // tappable + labeled quadrants
//                               ..._buildSegments(wheelSize),
//
//                               // top selector notch
//                               Positioned(
//                                 top: -6,
//                                 child: Container(
//                                   width: 18,
//                                   height: 18,
//                                   decoration: BoxDecoration(
//                                     color: Colors.white,
//                                     shape: BoxShape.circle,
//                                     border: Border.all(
//                                         color: kWheelIndigo, width: 3),
//                                     boxShadow: [
//                                       BoxShadow(
//                                         color: Colors.black.withOpacity(0.15),
//                                         blurRadius: 6,
//                                       ),
//                                     ],
//                                   ),
//                                 ),
//                               ),
//
//                               // center shield circle
//                               Container(
//                                 width: wheelSize * 0.27,
//                                 height: wheelSize * 0.27,
//                                 decoration: BoxDecoration(
//                                   shape: BoxShape.circle,
//                                   color: Colors.white,
//                                   boxShadow: [
//                                     BoxShadow(
//                                       color: Colors.black.withOpacity(0.12),
//                                       blurRadius: 18,
//                                       offset: const Offset(0, 6),
//                                     ),
//                                   ],
//                                 ),
//                                 child: Center(
//                                   child: Container(
//                                     width: wheelSize * 0.16,
//                                     height: wheelSize * 0.16,
//                                     decoration: const BoxDecoration(
//                                       shape: BoxShape.circle,
//                                       gradient: LinearGradient(
//                                         colors: [
//                                           kWheelIndigo,
//                                           Color(0xFF4C3FD6),
//                                         ],
//                                         begin: Alignment.topLeft,
//                                         end: Alignment.bottomRight,
//                                       ),
//                                     ),
//                                     child: const Icon(Icons.shield_rounded,
//                                         color: Colors.white, size: 22),
//                                   ),
//                                 ),
//                               ),
//                             ],
//                           ),
//                         );
//                       }),
//                     ),
//                   );
//                 },
//               ),
//             ),
//
//             // ---------------- rotate hint ----------------
//             Column(
//               children: [
//                 Icon(Icons.back_hand_outlined,
//                     color: Colors.grey.shade400, size: 26),
//                 const SizedBox(height: 6),
//                 Text(
//                   "Rotate the wheel\nand release to select",
//                   textAlign: TextAlign.center,
//                   style: TextStyle(
//                     color: Colors.grey.shade500,
//                     fontSize: 12,
//                     height: 1.35,
//                   ),
//                 ),
//               ],
//             ),
//
//             const SizedBox(height: 18),
//
//             // ---------------- tip card ----------------
//             Padding(
//               padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
//               child: Container(
//                 padding: const EdgeInsets.all(12),
//                 decoration: BoxDecoration(
//                   color: Colors.white,
//                   borderRadius: BorderRadius.circular(16),
//                   boxShadow: [
//                     BoxShadow(
//                       color: Colors.black.withOpacity(0.04),
//                       blurRadius: 10,
//                       offset: const Offset(0, 3),
//                     ),
//                   ],
//                 ),
//                 child: Row(
//                   crossAxisAlignment: CrossAxisAlignment.start,
//                   children: [
//                     Container(
//                       width: 34,
//                       height: 34,
//                       decoration: BoxDecoration(
//                         color: kWheelIndigo.withOpacity(0.12),
//                         shape: BoxShape.circle,
//                       ),
//                       child: const Icon(Icons.lightbulb_outline_rounded,
//                           color: kWheelIndigo, size: 18),
//                     ),
//                     const SizedBox(width: 10),
//                     Expanded(
//                       child: Text(
//                         "You can always add more devices later "
//                             "from the Devices tab.",
//                         style: TextStyle(
//                           color: Colors.grey.shade700,
//                           fontSize: 12.5,
//                           height: 1.4,
//                         ),
//                       ),
//                     ),
//                   ],
//                 ),
//               ),
//             ),
//           ],
//         ),
//       ),
//     );
//   }
//
//   List<Widget> _buildSegments(double wheelSize) {
//     final radius = wheelSize / 2;
//     final midR = radius * 0.62;
//     final labelWidth = radius * 0.72;
//
//     final widgets = <Widget>[];
//     for (var i = 0; i < kDeviceTypes.length; i++) {
//       final type = kDeviceTypes[i];
//       final centerAngle = _baseCenterAngles[i] + _rotation;
//       final dx = radius + midR * math.cos(centerAngle);
//       final dy = radius + midR * math.sin(centerAngle);
//
//       widgets.add(
//         Positioned(
//           left: dx - labelWidth / 2,
//           top: dy - labelWidth * 0.55,
//           child: GestureDetector(
//             behavior: HitTestBehavior.opaque,
//             onTap: () => _selectDirectly(i),
//             child: SizedBox(
//               width: labelWidth,
//               child: Column(
//                 mainAxisSize: MainAxisSize.min,
//                 children: [
//                   Icon(type.icon, color: Colors.white, size: wheelSize * 0.075),
//                   SizedBox(height: wheelSize * 0.012),
//                   Text(
//                     type.title,
//                     textAlign: TextAlign.center,
//                     maxLines: 1,
//                     overflow: TextOverflow.ellipsis,
//                     style: TextStyle(
//                       color: Colors.white,
//                       fontSize: wheelSize * 0.045,
//                       fontWeight: FontWeight.bold,
//                     ),
//                   ),
//                   SizedBox(height: wheelSize * 0.006),
//                   Text(
//                     type.subtitle,
//                     textAlign: TextAlign.center,
//                     maxLines: 2,
//                     overflow: TextOverflow.ellipsis,
//                     style: TextStyle(
//                       color: Colors.white.withOpacity(0.85),
//                       fontSize: wheelSize * 0.032,
//                       height: 1.25,
//                     ),
//                   ),
//                 ],
//               ),
//             ),
//           ),
//         ),
//       );
//     }
//     return widgets;
//   }
// }
//
// // ============================================================
// // WHEEL PAINTER — 4 solid pie quadrants (safe pie-slice construction:
// // moveTo(center) -> lineTo(edge) -> arcTo -> close, no annulus math,
// // so it can't self-intersect like the earlier ring bug).
// // ============================================================
//
// class _WheelPainter extends CustomPainter {
//   final double rotation;
//   const _WheelPainter({required this.rotation});
//
//   static const _sweep = math.pi / 2;
//   static const _baseCenterAngles = [-math.pi / 2, 0.0, math.pi / 2, math.pi];
//
//   @override
//   void paint(Canvas canvas, Size size) {
//     final center = Offset(size.width / 2, size.height / 2);
//     final radius = size.width / 2;
//
//     for (var i = 0; i < kDeviceTypes.length; i++) {
//       final startAngle = _baseCenterAngles[i] - _sweep / 2 + rotation;
//       final type = kDeviceTypes[i];
//
//       final paint = Paint()
//         ..style = PaintingStyle.fill
//         ..shader = LinearGradient(
//           colors: type.gradient,
//           begin: Alignment.topLeft,
//           end: Alignment.bottomRight,
//         ).createShader(Rect.fromCircle(center: center, radius: radius));
//
//       final path = Path()
//         ..moveTo(center.dx, center.dy)
//         ..lineTo(
//           center.dx + radius * math.cos(startAngle),
//           center.dy + radius * math.sin(startAngle),
//         )
//         ..arcTo(
//           Rect.fromCircle(center: center, radius: radius),
//           startAngle,
//           _sweep,
//           false,
//         )
//         ..close();
//
//       canvas.drawPath(path, paint);
//     }
//
//     // thin white separators between quadrants
//     final linePaint = Paint()
//       ..color = const Color(0xFFF3F2FB)
//       ..strokeWidth = 4;
//     for (var i = 0; i < kDeviceTypes.length; i++) {
//       final angle = _baseCenterAngles[i] - _sweep / 2 + rotation;
//       canvas.drawLine(
//         center,
//         Offset(
//           center.dx + radius * math.cos(angle),
//           center.dy + radius * math.sin(angle),
//         ),
//         linePaint,
//       );
//     }
//
//     // subtle outer ring
//     final ringPaint = Paint()
//       ..style = PaintingStyle.stroke
//       ..strokeWidth = 2
//       ..color = Colors.white.withOpacity(0.6);
//     canvas.drawCircle(center, radius - 1, ringPaint);
//   }
//
//   @override
//   bool shouldRepaint(covariant _WheelPainter oldDelegate) =>
//       oldDelegate.rotation != rotation;
// }
//
// // ============================================================
// // SMALL HELPERS
// // ============================================================
//
// class _RoundIconButton extends StatelessWidget {
//   final IconData icon;
//   final VoidCallback onTap;
//   const _RoundIconButton({required this.icon, required this.onTap});
//
//   @override
//   Widget build(BuildContext context) {
//     return GestureDetector(
//       onTap: onTap,
//       child: Container(
//         width: 38,
//         height: 38,
//         decoration: BoxDecoration(
//           shape: BoxShape.circle,
//           color: Colors.white,
//           boxShadow: [
//             BoxShadow(
//               color: Colors.black.withOpacity(0.05),
//               blurRadius: 8,
//               offset: const Offset(0, 2),
//             ),
//           ],
//         ),
//         child: Icon(icon, color: const Color(0xFF3A3F52), size: 20),
//       ),
//     );
//   }
// }
//
// /// Thin wrapper so this file has no hard dependency on
// /// package:flutter/services.dart just for one haptic call — swap this
// /// for `HapticFeedback.selectionClick()` if you already import services.
// class HapticFeedbackHelper {
//   static void lightTap() {
//     // Intentionally a no-op stub. Replace with:
//     //   import 'package:flutter/services.dart';
//     //   HapticFeedback.selectionClick();
//     // in your project if you want haptics on selection.
//   }
// }