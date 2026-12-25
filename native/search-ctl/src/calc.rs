//! Safe recursive-descent math expression evaluator (zero eval, zero external crates).

#[derive(Debug, Clone, PartialEq)]
enum Token {
    Num(f64),
    Ident(String),
    Plus,
    Minus,
    Star,
    Slash,
    Percent,
    Caret,
    Amp,
    Pipe,
    Shl,
    Shr,
    LParen,
    RParen,
    Comma,
}

#[derive(Debug, Clone)]
pub struct CalcResult {
    pub expression: String,
    pub formatted: String,
    pub hex_hint: Option<String>,
}

fn tokenize(input: &str) -> Result<(Vec<Token>, bool), ()> {
    let bytes = input.as_bytes();
    let mut i = 0;
    let mut tokens = Vec::new();
    let mut has_math_signal = false;

    while i < bytes.len() {
        let c = bytes[i] as char;
        if c.is_whitespace() {
            i += 1;
            continue;
        }
        // Prefixed integer literals: 0x, 0b, 0o
        if c == '0' && i + 1 < bytes.len() {
            let next = (bytes[i + 1] as char).to_ascii_lowercase();
            if matches!(next, 'x' | 'b' | 'o') {
                let radix = match next {
                    'x' => 16,
                    'b' => 2,
                    _ => 8,
                };
                i += 2;
                let start = i;
                while i < bytes.len() {
                    let ch = bytes[i] as char;
                    if ch == '_' || ch.is_digit(radix) {
                        i += 1;
                    } else {
                        break;
                    }
                }
                if i == start {
                    return Err(());
                }
                let raw: String = input[start..i].chars().filter(|&ch| ch != '_').collect();
                let v = u64::from_str_radix(&raw, radix).map_err(|_| ())?;
                tokens.push(Token::Num(v as f64));
                has_math_signal = true;
                continue;
            }
        }
        // Decimal / floating-point numbers
        if c.is_ascii_digit() || (c == '.' && i + 1 < bytes.len() && (bytes[i + 1] as char).is_ascii_digit()) {
            let start = i;
            let mut seen_dot = false;
            while i < bytes.len() {
                let ch = bytes[i] as char;
                if ch.is_ascii_digit() || ch == '_' {
                    i += 1;
                } else if ch == '.' && !seen_dot {
                    seen_dot = true;
                    i += 1;
                } else {
                    break;
                }
            }
            if i < bytes.len() && matches!(bytes[i] as char, 'e' | 'E') {
                let e_pos = i;
                i += 1;
                if i < bytes.len() && matches!(bytes[i] as char, '+' | '-') {
                    i += 1;
                }
                let exp_start = i;
                while i < bytes.len() && (bytes[i] as char).is_ascii_digit() {
                    i += 1;
                }
                if i == exp_start {
                    i = e_pos;
                }
            }
            let raw: String = input[start..i].chars().filter(|&ch| ch != '_').collect();
            let v: f64 = raw.parse().map_err(|_| ())?;
            tokens.push(Token::Num(v));
            continue;
        }
        // Identifiers (constants & functions)
        if c.is_ascii_alphabetic() {
            let start = i;
            while i < bytes.len() && ((bytes[i] as char).is_ascii_alphanumeric() || bytes[i] == b'_') {
                i += 1;
            }
            tokens.push(Token::Ident(input[start..i].to_ascii_lowercase()));
            continue;
        }
        // Operators
        match c {
            '+' => { tokens.push(Token::Plus); has_math_signal = true; i += 1; }
            '-' => { tokens.push(Token::Minus); has_math_signal = true; i += 1; }
            '*' => {
                if i + 1 < bytes.len() && bytes[i + 1] == b'*' {
                    tokens.push(Token::Caret);
                    i += 2;
                } else {
                    tokens.push(Token::Star);
                    i += 1;
                }
                has_math_signal = true;
            }
            '/' => { tokens.push(Token::Slash); has_math_signal = true; i += 1; }
            '%' => { tokens.push(Token::Percent); has_math_signal = true; i += 1; }
            '^' => { tokens.push(Token::Caret); has_math_signal = true; i += 1; }
            '&' => { tokens.push(Token::Amp); has_math_signal = true; i += 1; }
            '|' => { tokens.push(Token::Pipe); has_math_signal = true; i += 1; }
            '<' if i + 1 < bytes.len() && bytes[i + 1] == b'<' => {
                tokens.push(Token::Shl);
                has_math_signal = true;
                i += 2;
            }
            '>' if i + 1 < bytes.len() && bytes[i + 1] == b'>' => {
                tokens.push(Token::Shr);
                has_math_signal = true;
                i += 2;
            }
            '(' => { tokens.push(Token::LParen); has_math_signal = true; i += 1; }
            ')' => { tokens.push(Token::RParen); i += 1; }
            ',' => { tokens.push(Token::Comma); i += 1; }
            _ => return Err(()),
        }
    }

    Ok((tokens, has_math_signal))
}

struct Parser {
    tokens: Vec<Token>,
    pos: usize,
}

impl Parser {
    fn peek(&self) -> Option<&Token> {
        self.tokens.get(self.pos)
    }

    fn next(&mut self) -> Option<Token> {
        let t = self.tokens.get(self.pos).cloned();
        if t.is_some() {
            self.pos += 1;
        }
        t
    }

    fn parse_expr(&mut self) -> Result<f64, ()> {
        self.parse_bitor()
    }

    fn parse_bitor(&mut self) -> Result<f64, ()> {
        let mut lhs = self.parse_bitand()?;
        while matches!(self.peek(), Some(Token::Pipe)) {
            self.next();
            let rhs = self.parse_bitand()?;
            lhs = ((lhs as i64) | (rhs as i64)) as f64;
        }
        Ok(lhs)
    }

    fn parse_bitand(&mut self) -> Result<f64, ()> {
        let mut lhs = self.parse_shift()?;
        while matches!(self.peek(), Some(Token::Amp)) {
            self.next();
            let rhs = self.parse_shift()?;
            lhs = ((lhs as i64) & (rhs as i64)) as f64;
        }
        Ok(lhs)
    }

    fn parse_shift(&mut self) -> Result<f64, ()> {
        let mut lhs = self.parse_add()?;
        loop {
            match self.peek() {
                Some(Token::Shl) => {
                    self.next();
                    let rhs = self.parse_add()?;
                    let sh = (rhs as i64).clamp(0, 62) as u32;
                    lhs = ((lhs as i64).wrapping_shl(sh)) as f64;
                }
                Some(Token::Shr) => {
                    self.next();
                    let rhs = self.parse_add()?;
                    let sh = (rhs as i64).clamp(0, 62) as u32;
                    lhs = ((lhs as i64).wrapping_shr(sh)) as f64;
                }
                _ => break,
            }
        }
        Ok(lhs)
    }

    fn parse_add(&mut self) -> Result<f64, ()> {
        let mut lhs = self.parse_mul()?;
        loop {
            match self.peek() {
                Some(Token::Plus) => {
                    self.next();
                    lhs += self.parse_mul()?;
                }
                Some(Token::Minus) => {
                    self.next();
                    lhs -= self.parse_mul()?;
                }
                _ => break,
            }
        }
        Ok(lhs)
    }

    fn parse_mul(&mut self) -> Result<f64, ()> {
        let mut lhs = self.parse_pow()?;
        loop {
            match self.peek() {
                Some(Token::Star) => {
                    self.next();
                    lhs *= self.parse_pow()?;
                }
                Some(Token::Slash) => {
                    self.next();
                    let rhs = self.parse_pow()?;
                    if rhs == 0.0 {
                        return Err(());
                    }
                    lhs /= rhs;
                }
                Some(Token::Percent) => {
                    self.next();
                    let rhs = self.parse_pow()?;
                    if rhs == 0.0 {
                        return Err(());
                    }
                    lhs %= rhs;
                }
                _ => break,
            }
        }
        Ok(lhs)
    }

    // Power is right-associative: 2^3^2 = 2^(3^2) = 512
    fn parse_pow(&mut self) -> Result<f64, ()> {
        let base = self.parse_unary()?;
        if matches!(self.peek(), Some(Token::Caret)) {
            self.next();
            let exp = self.parse_pow()?;
            Ok(base.powf(exp))
        } else {
            Ok(base)
        }
    }

    fn parse_unary(&mut self) -> Result<f64, ()> {
        match self.peek() {
            Some(Token::Plus) => {
                self.next();
                self.parse_unary()
            }
            Some(Token::Minus) => {
                self.next();
                Ok(-self.parse_unary()?)
            }
            _ => self.parse_primary(),
        }
    }

    fn parse_primary(&mut self) -> Result<f64, ()> {
        match self.next() {
            Some(Token::Num(v)) => Ok(v),
            Some(Token::LParen) => {
                let v = self.parse_expr()?;
                if !matches!(self.next(), Some(Token::RParen)) {
                    return Err(());
                }
                Ok(v)
            }
            Some(Token::Ident(name)) => {
                if matches!(self.peek(), Some(Token::LParen)) {
                    self.next(); // consume '('
                    let mut args = Vec::new();
                    if !matches!(self.peek(), Some(Token::RParen)) {
                        loop {
                            args.push(self.parse_expr()?);
                            if matches!(self.peek(), Some(Token::Comma)) {
                                self.next();
                            } else {
                                break;
                            }
                        }
                    }
                    if !matches!(self.next(), Some(Token::RParen)) {
                        return Err(());
                    }
                    eval_func(&name, &args)
                } else {
                    match name.as_str() {
                        "pi" => Ok(std::f64::consts::PI),
                        "e" => Ok(std::f64::consts::E),
                        "tau" => Ok(std::f64::consts::TAU),
                        _ => Err(()),
                    }
                }
            }
            _ => Err(()),
        }
    }
}

fn eval_func(name: &str, args: &[f64]) -> Result<f64, ()> {
    match (name, args.len()) {
        ("sqrt", 1) => if args[0] >= 0.0 { Ok(args[0].sqrt()) } else { Err(()) },
        ("abs", 1) => Ok(args[0].abs()),
        ("sin", 1) => Ok(args[0].sin()),
        ("cos", 1) => Ok(args[0].cos()),
        ("tan", 1) => Ok(args[0].tan()),
        ("ln" | "log", 1) => if args[0] > 0.0 { Ok(args[0].ln()) } else { Err(()) },
        ("log2", 1) => if args[0] > 0.0 { Ok(args[0].log2()) } else { Err(()) },
        ("log10", 1) => if args[0] > 0.0 { Ok(args[0].log10()) } else { Err(()) },
        ("floor", 1) => Ok(args[0].floor()),
        ("ceil", 1) => Ok(args[0].ceil()),
        ("round", 1) => Ok(args[0].round()),
        ("min", n) if n >= 2 => Ok(args.iter().copied().fold(f64::INFINITY, f64::min)),
        ("max", n) if n >= 2 => Ok(args.iter().copied().fold(f64::NEG_INFINITY, f64::max)),
        _ => Err(()),
    }
}

/// Format a floating-point number cleanly without IEEE-754 noise (e.g. 0.1 + 0.2 -> "0.3").
pub fn format_number(val: f64) -> String {
    if !val.is_finite() {
        return String::new();
    }
    let v = if val.abs() < 1e-13 { 0.0 } else { val };
    let rounded = v.round();
    if (v - rounded).abs() < 1e-11 && v.abs() < 1e15 {
        return format!("{}", rounded as i64);
    }
    if v.abs() >= 1e15 || (v != 0.0 && v.abs() < 1e-9) {
        return format!("{v:.6e}");
    }
    // Round to 10 decimal places to eliminate 0.30000000000000004 noise
    let s = format!("{v:.10}");
    let trimmed = s.trim_end_matches('0').trim_end_matches('.');
    if trimmed == "-0" {
        "0".to_string()
    } else {
        trimmed.to_string()
    }
}

/// Evaluate a query string as math if prefixed with `=` or if it is a complete math expression.
pub fn eval_query(input: &str) -> Option<CalcResult> {
    let trimmed = input.trim();
    if trimmed.is_empty() {
        return None;
    }
    let (explicit, expr) = if let Some(rest) = trimmed.strip_prefix('=') {
        (true, rest.trim())
    } else {
        (false, trimmed)
    };
    if expr.is_empty() {
        return None;
    }

    let (tokens, has_math_signal) = tokenize(expr).ok()?;
    if tokens.is_empty() {
        return None;
    }
    if !explicit && !has_math_signal {
        return None;
    }

    let mut parser = Parser { tokens, pos: 0 };
    let val = parser.parse_expr().ok()?;
    if parser.pos != parser.tokens.len() || !val.is_finite() {
        return None;
    }

    let formatted = format_number(val);
    if formatted.is_empty() {
        return None;
    }
    // Provide hex hint when bitwise/hex/bin/oct literals were involved and result is a small integer
    let has_bit_or_radix = expr.contains("0x")
        || expr.contains("0X")
        || expr.contains("0b")
        || expr.contains("0B")
        || expr.contains('&')
        || expr.contains('|')
        || expr.contains("<<")
        || expr.contains(">>");
    let hex_hint = if has_bit_or_radix
        && (val - val.round()).abs() < 1e-11
        && val >= 0.0
        && val <= (u64::MAX as f64)
    {
        Some(format!("0x{:x}", val as u64))
    } else {
        None
    };

    Some(CalcResult {
        expression: expr.to_string(),
        formatted,
        hex_hint,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn handles_float_precision_and_precedence() {
        assert_eq!(eval_query("0.1 + 0.2").unwrap().formatted, "0.3");
        assert_eq!(eval_query("2 + 3 * 4").unwrap().formatted, "14");
        assert_eq!(eval_query("(1920 / 16) * 9").unwrap().formatted, "1080");
        assert_eq!(eval_query("2^10").unwrap().formatted, "1024");
        assert_eq!(eval_query("sqrt(144) + 2^8").unwrap().formatted, "268");
        assert_eq!(eval_query("= pi").unwrap().formatted, "3.1415926536");
    }

    #[test]
    fn handles_bitwise_and_radix_prefixes() {
        let r = eval_query("0xff & 0x0f").unwrap();
        assert_eq!(r.formatted, "15");
        assert_eq!(r.hex_hint.as_deref(), Some("0xf"));
        assert_eq!(eval_query("1 << 10").unwrap().formatted, "1024");
        assert_eq!(eval_query("0b1010 + 0o10").unwrap().formatted, "18");
    }

    #[test]
    fn ignores_plain_words_and_bare_numbers() {
        assert!(eval_query("firefox").is_none());
        assert!(eval_query("2048").is_none());
        assert!(eval_query("e").is_none());
        assert!(eval_query("= 2048").is_some());
    }
}
