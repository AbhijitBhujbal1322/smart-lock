import 'package:flutter/material.dart';
import 'dart:async';
import 'dart:math';

import 'login_screen.dart';

class SplashScreen extends StatefulWidget {
  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with TickerProviderStateMixin {

  late AnimationController _mainController;
  late AnimationController _particleController;

  late Animation<double> _scaleAnim;
  late Animation<double> _fadeAnim;

  @override
  void initState() {
    super.initState();

    // ===== MAIN ANIMATION =====
    _mainController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..forward();

    _scaleAnim = Tween(begin: 0.7, end: 1.0).animate(
      CurvedAnimation(parent: _mainController, curve: Curves.easeOutBack),
    );

    _fadeAnim = CurvedAnimation(
      parent: _mainController,
      curve: Curves.easeIn,
    );

    // ===== PARTICLE ANIMATION =====
    _particleController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    )..repeat();

    // ===== NAVIGATION =====
    Timer(const Duration(seconds: 3), () {
      if (mounted) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (context) => LoginScreen(),
          ),
        );
      }
    });
  }

  @override
  void dispose() {
    _mainController.dispose();
    _particleController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(

      body: FadeTransition(
        opacity: _fadeAnim,
        child: Container(

          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [
                Color(0xFF000000),
                Color(0xFF121212),
                Color(0xFF1F1F1F),
              ],
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
            ),
          ),

          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [

              // ================= ANIMATION =================
              Center(
                child: AnimatedBuilder(
                  animation: Listenable.merge([_mainController, _particleController]),
                  builder: (context, child) {

                    return Transform.scale(
                      scale: _scaleAnim.value,

                      child: Stack(
                        alignment: Alignment.center,
                        children: [

                          // ===== PARTICLE BURST =====
                          SizedBox(
                            width: 260,
                            height: 260,
                            child: Stack(
                              children: List.generate(30, (i) {
                                double progress =
                                    (_particleController.value + i * 0.03) % 1;

                                double angle = i * (2 * pi / 30);
                                double radius = 120 * progress;

                                return Positioned(
                                  left: 130 + radius * cos(angle) - 2,
                                  top: 130 + radius * sin(angle) - 2,
                                  child: Opacity(
                                    opacity: 1 - progress,
                                    child: Container(
                                      width: 4,
                                      height: 4,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: Colors.blueAccent,
                                        boxShadow: [
                                          BoxShadow(
                                            color: Colors.blueAccent.withOpacity(0.9),
                                            blurRadius: 10,
                                          )
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              }),
                            ),
                          ),

                          // ===== ROTATING RING =====
                          Transform.rotate(
                            angle: _particleController.value * 2 * pi,
                            child: Container(
                              width: 220,
                              height: 220,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: SweepGradient(
                                  colors: [
                                    Colors.transparent,
                                    Colors.blueAccent.withOpacity(0.4),
                                    Colors.cyanAccent.withOpacity(0.6),
                                    Colors.transparent,
                                  ],
                                ),
                              ),
                            ),
                          ),

                          // ===== GLOW CORE =====
                          Container(
                            width: 170,
                            height: 170,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: Colors.blueAccent.withOpacity(0.08),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.blueAccent.withOpacity(0.6),
                                  blurRadius: 60,
                                  spreadRadius: 15,
                                )
                              ],
                            ),
                          ),

                          // ===== ICON =====
                          const Icon(
                            Icons.home_rounded,
                            size: 90,
                            color: Colors.white,
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),

              const SizedBox(height: 30),

              // ================= TITLE =================
              const Text(
                "Smart Home",
                style: TextStyle(
                  fontSize: 28,
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1.5,
                ),
              ),

              const SizedBox(height: 10),

              // ================= TAGLINE =================
              const Text(
                "Secure Living Simplified",
                style: TextStyle(
                  fontSize: 14,
                  color: Colors.white70,
                  letterSpacing: 1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}