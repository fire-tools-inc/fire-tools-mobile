import 'package:material_ui/material_ui.dart';

/// One line of news above the page, with an action.
class BannerRow extends StatelessWidget {
  const BannerRow({
    super.key,
    required this.icon,
    required this.color,
    required this.onColor,
    required this.text,
    this.actionLabel,
    this.onAction,
    this.closeLabel,
    this.onClose,
  });

  final IconData icon;
  final Color color;
  final Color onColor;
  final String text;
  final String? actionLabel;
  final VoidCallback? onAction;
  final String? closeLabel;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Material(
        color: color,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Row(
            children: [
              Icon(icon, size: 20, color: onColor),
              const SizedBox(width: 12),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(text, style: TextStyle(color: onColor)),
                ),
              ),
              if (actionLabel != null)
                TextButton(
                  onPressed: onAction,
                  child: Text(actionLabel!, style: TextStyle(color: onColor)),
                ),
              if (onClose != null)
                IconButton(
                  onPressed: onClose,
                  tooltip: closeLabel,
                  icon: Icon(Icons.close, size: 20, color: onColor),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
