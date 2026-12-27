import 'package:flutter/material.dart';
import '../../theme/pilot_theme_tokens.dart';

enum ReaderApiIconType { omapi, telephony }

class ReaderApiIcon extends StatelessWidget {
  final ReaderApiIconType type;
  final double size;
  final Color color;

  const ReaderApiIcon({
    super.key,
    required this.type,
    required this.color,
    this.size = 20,
  });

  static bool isOmapiReader(String? readerId) {
    return readerId?.startsWith('omapi:') ?? false;
  }

  static bool isTelephonyReader(String? readerId) {
    if (readerId == null) return false;
    return readerId.startsWith('tmapi:') || readerId.contains('|telephony:');
  }

  static Widget? forReaderId(
    String? readerId, {
    required BuildContext context,
    double size = 20,
    Color? color,
  }) {
    final tokens = PilotThemeTokens.of(context);
    if (isOmapiReader(readerId)) {
      return ReaderApiIcon(
        type: ReaderApiIconType.omapi,
        size: size,
        color: color ?? tokens.secondary,
      );
    }
    if (isTelephonyReader(readerId)) {
      return ReaderApiIcon(
        type: ReaderApiIconType.telephony,
        size: size,
        color: color ?? tokens.gold,
      );
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: _ReaderApiIconPainter(type, color)),
    );
  }
}

class _ReaderApiIconPainter extends CustomPainter {
  final ReaderApiIconType type;
  final Color color;

  const _ReaderApiIconPainter(this.type, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    switch (type) {
      case ReaderApiIconType.omapi:
        _paintOmapi(canvas, size);
      case ReaderApiIconType.telephony:
        _paintTelephony(canvas, size);
    }
  }

  void _paintOmapi(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = (w * 0.088).clamp(1.2, 2.0)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()
      ..color = color.withValues(alpha: 0.16)
      ..style = PaintingStyle.fill;

    // Clean chamfered SIM card outline
    final r = w * 0.11;
    final simPath = Path()
      ..moveTo(w * 0.20 + r, h * 0.10)
      ..lineTo(w * 0.60, h * 0.10)
      ..lineTo(w * 0.80, h * 0.30)
      ..lineTo(w * 0.80, h * 0.90 - r)
      ..quadraticBezierTo(w * 0.80, h * 0.90, w * 0.80 - r, h * 0.90)
      ..lineTo(w * 0.20 + r, h * 0.90)
      ..quadraticBezierTo(w * 0.20, h * 0.90, w * 0.20, h * 0.90 - r)
      ..lineTo(w * 0.20, h * 0.10 + r)
      ..quadraticBezierTo(w * 0.20, h * 0.10, w * 0.20 + r, h * 0.10)
      ..close();

    canvas.drawPath(simPath, fill);
    canvas.drawPath(simPath, stroke);

    // Crisp gold-pad chip die inside SIM
    final chipRect = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(w * 0.50, h * 0.56),
        width: w * 0.34,
        height: h * 0.32,
      ),
      Radius.circular(w * 0.06),
    );
    canvas.drawRRect(chipRect, stroke);
    canvas.drawLine(
      Offset(w * 0.33, h * 0.56),
      Offset(w * 0.67, h * 0.56),
      stroke,
    );
  }

  void _paintTelephony(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = (w * 0.088).clamp(1.2, 2.0)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()
      ..color = color.withValues(alpha: 0.16)
      ..style = PaintingStyle.fill;

    final phone = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.18, h * 0.10, w * 0.64, h * 0.80),
      Radius.circular(w * 0.13),
    );
    canvas.drawRRect(phone, fill);
    canvas.drawRRect(phone, stroke);

    // Clean cellular signal bars inside handset
    final barPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = (w * 0.095).clamp(1.3, 2.1)
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(w * 0.36, h * 0.68), Offset(w * 0.36, h * 0.58), barPaint);
    canvas.drawLine(Offset(w * 0.50, h * 0.68), Offset(w * 0.50, h * 0.46), barPaint);
    canvas.drawLine(Offset(w * 0.64, h * 0.68), Offset(w * 0.64, h * 0.34), barPaint);
  }

  @override
  bool shouldRepaint(covariant _ReaderApiIconPainter oldDelegate) {
    return oldDelegate.type != type || oldDelegate.color != color;
  }
}
