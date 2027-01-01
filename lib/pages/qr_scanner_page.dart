import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../theme/pilot_theme_tokens.dart';

/// Titanium Optical Viewfinder for GSMA `LPA:1$` QR Code scanning.
///
/// Features 4 precision Cobalt-Indigo corner brackets, an optical dark vignette
/// mask, reduce-motion-aware scan line, top back/torch hardware capsules, and
/// a bottom `46dp` gallery decoder button.
class QrScannerPage extends StatefulWidget {
  const QrScannerPage({super.key});

  @override
  State<QrScannerPage> createState() => _QrScannerPageState();
}

class _QrScannerPageState extends State<QrScannerPage>
    with SingleTickerProviderStateMixin {
  final MobileScannerController controller = MobileScannerController(
    formats: [BarcodeFormat.qrCode],
  );
  late final AnimationController _scanAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2200),
  );

  bool _scanned = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (reduceMotion) {
      if (_scanAnim.isAnimating) _scanAnim.stop();
    } else if (!_scanAnim.isAnimating) {
      _scanAnim.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _scanAnim.dispose();
    controller.dispose();
    super.dispose();
  }

  Future<void> _pickFromGallery() async {
    final result = await FilePicker.platform.pickFiles(type: FileType.image);
    final path = result?.files.single.path;
    if (path == null) return;
    final capture = await controller.analyzeImage(path);
    if (capture != null && capture.barcodes.isNotEmpty) {
      final code = capture.barcodes.first.rawValue;
      if (code != null && mounted) {
        Navigator.pop(context, code);
        return;
      }
    }
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('未在所选图片中识别到有效的二维码')));
  }

  @override
  Widget build(BuildContext context) {
    final darkTokens = PilotThemeTokens.resolve(isDark: true);
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    const frameSize = 252.0;
    final cobaltAccent = darkTokens.primary;

    return Scaffold(
      backgroundColor: darkTokens.background,
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: controller,
            onDetect: (capture) {
              if (_scanned) return;
              for (final barcode in capture.barcodes) {
                if (barcode.rawValue != null) {
                  setState(() => _scanned = true);
                  Navigator.pop(context, barcode.rawValue);
                  break;
                }
              }
            },
          ),
          // Optical vignette mask + 4 precision Titanium Cobalt-Indigo corner brackets
          IgnorePointer(
            child: CustomPaint(
              painter: _TitaniumViewfinderPainter(
                frameSize: frameSize,
                accentColor: cobaltAccent,
                maskColor: darkTokens.background.withValues(alpha: 0.72),
                hairlineColor: darkTokens.onPrimary.withValues(alpha: 0.18),
              ),
            ),
          ),
          // Subtle Laser Scan Line (respects system reduce-motion)
          IgnorePointer(
            child: Center(
              child: SizedBox(
                width: frameSize - 28,
                height: frameSize - 28,
                child: AnimatedBuilder(
                  animation: _scanAnim,
                  builder: (context, _) {
                    final t = reduceMotion ? 0.5 : _scanAnim.value;
                    return Align(
                      alignment: Alignment(0, (t * 2) - 1),
                      child: Container(
                        height: 2,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(2),
                          gradient: LinearGradient(
                            colors: [
                              cobaltAccent.withValues(alpha: 0.0),
                              cobaltAccent.withValues(alpha: 0.85),
                              cobaltAccent.withValues(alpha: 0.0),
                            ],
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: cobaltAccent.withValues(alpha: 0.45),
                              blurRadius: 8,
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
          // Top Safe-Area Cockpit Bar (Back + Title + Torch)
          SafeArea(
            child: Align(
              alignment: Alignment.topCenter,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                child: Row(
                  children: [
                    _buildFloatingIconCapsule(
                      tokens: darkTokens,
                      tooltip: '返回',
                      icon: Icon(
                        Icons.arrow_back_ios_new_rounded,
                        size: 18,
                        color: darkTokens.onPrimary,
                      ),
                      onTap: () => Navigator.of(context).maybePop(),
                    ),
                    Expanded(
                      child: Text(
                        '扫描 eSIM 二维码',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: darkTokens.textPrimary,
                          fontSize: 16.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.2,
                        ),
                      ),
                    ),
                    ValueListenableBuilder(
                      valueListenable: controller,
                      builder: (context, state, _) {
                        final (icon, color) = switch (state.torchState) {
                          TorchState.on => (
                            Icons.flash_on_rounded,
                            darkTokens.warning,
                          ),
                          TorchState.auto => (
                            Icons.flash_auto_rounded,
                            darkTokens.onPrimary,
                          ),
                          TorchState.unavailable => (
                            Icons.flash_off_rounded,
                            darkTokens.onPrimary.withValues(alpha: 0.38),
                          ),
                          TorchState.off => (
                            Icons.flash_off_rounded,
                            darkTokens.onPrimary.withValues(alpha: 0.72),
                          ),
                        };
                        return _buildFloatingIconCapsule(
                          tokens: darkTokens,
                          tooltip: '闪光灯补光',
                          icon: Icon(icon, size: 19, color: color),
                          onTap: state.torchState == TorchState.unavailable
                              ? null
                              : () => controller.toggleTorch(),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
          // Bottom Guidance + Gallery Capsule
          SafeArea(
            child: Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: darkTokens.cockpitSurface.withValues(alpha: 0.82),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: darkTokens.border),
                      ),
                      child: Text(
                        '将运营商二维码置于取景框中央即可自动识别',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: darkTokens.textPrimary,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      height: 46,
                      child: FilledButton.icon(
                        onPressed: _pickFromGallery,
                        style: FilledButton.styleFrom(
                          backgroundColor: darkTokens.surfaceActive.withValues(
                            alpha: 0.92,
                          ),
                          foregroundColor: darkTokens.onPrimary,
                          padding: const EdgeInsets.symmetric(horizontal: 22),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                            side: BorderSide(
                              color: darkTokens.borderActive.withValues(
                                alpha: 0.65,
                              ),
                            ),
                          ),
                        ),
                        icon: Icon(
                          Icons.photo_library_outlined,
                          size: 18,
                          color: cobaltAccent,
                        ),
                        label: const Text(
                          '从相册选择二维码图片',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFloatingIconCapsule({
    required PilotThemeTokens tokens,
    required String tooltip,
    required Widget icon,
    required VoidCallback? onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: tokens.cockpitSurface.withValues(alpha: 0.82),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(13),
          side: BorderSide(color: tokens.border),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(13),
          onTap: onTap,
          child: SizedBox(width: 44, height: 44, child: Center(child: icon)),
        ),
      ),
    );
  }
}

class _TitaniumViewfinderPainter extends CustomPainter {
  const _TitaniumViewfinderPainter({
    required this.frameSize,
    required this.accentColor,
    required this.maskColor,
    required this.hairlineColor,
  });

  final double frameSize;
  final Color accentColor;
  final Color maskColor;
  final Color hairlineColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final frameRect = Rect.fromCenter(
      center: center,
      width: frameSize,
      height: frameSize,
    );
    const radius = Radius.circular(22);
    final cutout = RRect.fromRectAndRadius(frameRect, radius);

    // Dark optical vignette mask outside cutout
    final maskPath = Path()
      ..addRect(Offset.zero & size)
      ..addRRect(cutout)
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(maskPath, Paint()..color = maskColor);

    // Subtle full perimeter hairline
    canvas.drawRRect(
      cutout,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = hairlineColor,
    );

    // 4 Precision Cobalt-Indigo Corner Brackets
    final bracketPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.2
      ..strokeCap = StrokeCap.round
      ..color = accentColor;

    const arm = 26.0;
    const r = 22.0;
    final l = frameRect.left;
    final t = frameRect.top;
    final ri = frameRect.right;
    final b = frameRect.bottom;

    // Top-Left
    canvas.drawPath(
      Path()
        ..moveTo(l, t + arm)
        ..lineTo(l, t + r)
        ..arcToPoint(Offset(l + r, t), radius: const Radius.circular(r))
        ..lineTo(l + arm, t),
      bracketPaint,
    );
    // Top-Right
    canvas.drawPath(
      Path()
        ..moveTo(ri - arm, t)
        ..lineTo(ri - r, t)
        ..arcToPoint(Offset(ri, t + r), radius: const Radius.circular(r))
        ..lineTo(ri, t + arm),
      bracketPaint,
    );
    // Bottom-Right
    canvas.drawPath(
      Path()
        ..moveTo(ri, b - arm)
        ..lineTo(ri, b - r)
        ..arcToPoint(Offset(ri - r, b), radius: const Radius.circular(r))
        ..lineTo(ri - arm, b),
      bracketPaint,
    );
    // Bottom-Left
    canvas.drawPath(
      Path()
        ..moveTo(l + arm, b)
        ..lineTo(l + r, b)
        ..arcToPoint(Offset(l, b - r), radius: const Radius.circular(r))
        ..lineTo(l, b - arm),
      bracketPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _TitaniumViewfinderPainter oldDelegate) =>
      oldDelegate.frameSize != frameSize ||
      oldDelegate.accentColor != accentColor ||
      oldDelegate.maskColor != maskColor ||
      oldDelegate.hairlineColor != hairlineColor;
}
