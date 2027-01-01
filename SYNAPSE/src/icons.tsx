import { BookOpen, Box, Calendar, ChartCandlestick, Circle, Clapperboard, Code, Compass, Cpu, FileText, Folder, Gem, GitBranch, Globe, Hash, Image, Mail, MessageCircle, MousePointer2, Music, Notebook, Palette, PenTool, Search, ShoppingBasket, Sparkles, Star, Sunrise, Target, Terminal, Wallet, Zap, type LucideIcon } from "lucide-react";
export const ICONS: Record<string, LucideIcon> = {
  code: Code, terminal: Terminal, "git-branch": GitBranch, "mouse-pointer": MousePointer2, "pen-tool": PenTool, box: Box, clapperboard: Clapperboard, image: Image,
  notebook: Notebook, gem: Gem, compass: Compass, "book-open": BookOpen, "shopping-basket": ShoppingBasket, wallet: Wallet, "chart-candlestick": ChartCandlestick, hash: Hash, mail: Mail, calendar: Calendar, "message-circle": MessageCircle,
  sparkles: Sparkles, star: Star, search: Search, cpu: Cpu, globe: Globe, folder: Folder, "file-text": FileText, music: Music, target: Target, palette: Palette, sunrise: Sunrise, zap: Zap, circle: Circle,
};
export function Icon({ name, size = "1em" }: { name: string; size?: number | string }) {
  const C = ICONS[name] ?? Circle;
  return <C size={size} strokeWidth={1.5} aria-hidden />;
}
