import UIKit

/// How the letters of a language sound, for telling a misspelled word from a missed key.
///
/// Someone who isn't sure how a word is spelled doesn't miss a key. "Seperate" and "definately" put
/// E and A at opposite ends of the row, so tap distance rules out the right word. Compare how the
/// spellings sound instead.
struct SpellingSounds: Sendable {
    static let doubledLetterCost = 0.35

    private struct Rule: Sendable {
        let typed: [UInt16]
        let word: [UInt16]
        let cost: Double
    }

    /// A spelling with what the comparison needs to know about each letter.
    struct Letters {
        fileprivate let units: [UInt16]
        fileprivate let keys: [Int]
        fileprivate let vowels: [Bool]
        fileprivate let silent: [Double?]
        var count: Int { units.count }
    }

    private let vowels: Set<UInt16>
    private let silent: [UInt16: Double]
    private let rules: [UInt16: [Rule]]
    private let alphabet: KeyboardAlphabet
    /// English vowels blur into each other. Elsewhere a swap that isn't listed below is less likely,
    /// and is often a different ending instead.
    private let vowelSwap: Double
    /// The key each letter is on. Letters that share one differ only in their accents.
    private let keys: [UInt16: Int]

    @MainActor private static var cache = [KeyboardLanguage: SpellingSounds]()

    @MainActor static func of(_ language: KeyboardLanguage) -> SpellingSounds {
        if let sounds = cache[language] { return sounds }
        let sounds = SpellingSounds(language)
        cache[language] = sounds
        return sounds
    }

    private init(_ language: KeyboardLanguage) {
        let (vowels, sounds) = Self.table(for: language)
        self.vowels = Set(vowels.utf16)
        alphabet = language.alphabet
        vowelSwap = language == .english ? 0.5 : 0.8
        var silent = [UInt16: Double]()
        var rules = [UInt16: [Rule]]()
        for item in sounds.split(separator: " ") {
            let parts = item.split(separator: ":")
            let pair = parts[0].split(separator: "=", omittingEmptySubsequences: false).map { Array($0.utf16) }
            let cost = parts.count > 1 ? Double(parts[1])! : 0.6
            guard pair.count == 2, let first = pair[0].first else { continue }
            guard let other = pair[1].first else {
                silent[first] = cost
                continue
            }
            rules[first, default: []].append(Rule(typed: pair[0], word: pair[1], cost: cost))
            rules[other, default: []].append(Rule(typed: pair[1], word: pair[0], cost: cost))
        }
        self.silent = silent
        self.rules = rules
        var keys = [UInt16: Int]()
        let scripts: [ClosedRange<UInt16>] = [0x61...0x7A, 0xDF...0x24F, 0x370...0x4FF, 0x5D0...0x6D5, 0x1EA0...0x1EF9]
        for unit in scripts.joined() {
            if let scalar = Unicode.Scalar(unit) { keys[unit] = language.alphabet.keyIndex(for: scalar) }
        }
        self.keys = keys
    }

    func letters(_ word: String) -> Letters {
        let units = Array(word.utf16)
        return Letters(units: units, keys: units.map { keys[$0] ?? -1 }, vowels: units.map(vowels.contains),
                       silent: units.map { silent[$0] })
    }

    /// How far `typed` is from sounding like `word`. A wrong vowel, a missing double letter or an S
    /// for a C is an easy mistake to make. Returns nil past `limit`.
    func cost(_ typed: Letters, _ word: Letters, limit: Double) -> Double? {
        let width = word.count + 1
        var costs = [Double](repeating: .infinity, count: (typed.count + 1) * width)
        costs[0] = 0
        // People rarely get the first letter wrong or double it, and a final consonant is often a real ending.
        func edit(_ letters: Letters, _ index: Int, first: Bool, last: Bool) -> Double {
            if index > 0, letters.units[index - 1] == letters.units[index] {
                return Self.doubledLetterCost + (index == 1 && !letters.vowels[index] ? 1 : 0)
            }
            if let cost = letters.silent[index] { return cost + (first && cost > 0.6 ? 1 : 0) }
            return (letters.vowels[index] ? 0.9 : last ? 2.4 : 1.2) + (first ? 1 : 0)
        }
        // Nobody adds a vowel they can hear to the end of a word. "Thanky" is the start of "thank you".
        func extra(_ index: Int, first: Bool, last: Bool) -> Double {
            let isSilent = typed.units[index] == 101 && index > 0 && typed.units[index - 1] != 101
            return last && typed.vowels[index] && !isSilent ? 2.4 : edit(typed, index, first: first, last: last)
        }
        for i in 0...typed.count {
            for j in 0...word.count {
                let cost = costs[i * width + j]
                guard cost <= limit else { continue }
                func reach(_ a: Int, _ b: Int, _ extra: Double) {
                    costs[a * width + b] = min(costs[a * width + b], cost + extra)
                }
                let first = i == 0 || j == 0
                if i < typed.count {
                    reach(i + 1, j, extra(i, first: first, last: i == typed.count - 1 && j == word.count))
                }
                guard j < word.count else { continue }
                reach(i, j + 1, edit(word, j, first: first, last: j == word.count - 1 && i == typed.count))
                guard i < typed.count else { continue }
                let a = typed.units[i], b = word.units[j]
                if a == b {
                    reach(i + 1, j + 1, 0)
                } else if typed.keys[i] >= 0, typed.keys[i] == word.keys[j] {
                    reach(i + 1, j + 1, 0.2)
                } else {
                    let different = typed.vowels[i] && word.vowels[j] ? vowelSwap
                        : alphabet.keyDistance(typed.keys[i], word.keys[j]) <= 1.45 ? 1.1 : 1.9
                    reach(i + 1, j + 1, different + (first ? 1 : 0))
                }
                if a != b, i + 1 < typed.count, j + 1 < word.count, a == word.units[j + 1], typed.units[i + 1] == b {
                    // "Recieve" is a misspelling, but most other swaps are fingers out of order.
                    reach(i + 2, j + 2, typed.vowels[i] && word.vowels[j] ? 0.5 : 1)
                }
                for rule in rules[a] ?? [] where rule.word[0] == b
                    && typed.units.dropFirst(i).starts(with: rule.typed) && word.units.dropFirst(j).starts(with: rule.word) {
                    // "Fone" for "phone" is less common than the same swap later in a word.
                    reach(i + rule.typed.count, j + rule.word.count, rule.cost + (first && a != b ? 0.4 : 0))
                }
            }
        }
        let total = costs[costs.count - 1]
        return total <= limit ? total : nil
    }

    /// Vowels, then spellings people swap because they sound alike. "h=" is a letter that is easy to
    /// leave out or add. Each pair works in both directions and costs 0.6 unless it says otherwise.
    private static func table(for language: KeyboardLanguage) -> (vowels: String, sounds: String) {
        switch language {
        case .english:
            ("aeiouy", "c=s c=k c=q c=z d=t f=v g=j k=q s=x s=z x=z r=:0.9")
        case .spanish:
            ("aeiouáéíóúü", """
            b=v:0.3 ll=y:0.4 s=z:0.4 s=c:0.4 c=z:0.4 sc=c:0.4 sc=s:0.4 cc=c:0.4 xc=c:0.5 xc=s:0.5 g=j:0.4 h=:0.4 \
            qu=k:0.4 qu=c c=k x=s:0.4 x=cs x=cc m=n n=ñ:0.3 ps=s:0.4 hue=güe gü=gu:0.2 gu=w y=i d=:0.9 r=rr:0.35 mb=nv:0.5
            """)
        case .french:
            ("aeiouyàâäéèêëîïôöùûü", """
            c=s:0.5 c=ss:0.5 ç=s:0.4 ç=c:0.2 ç=ss:0.4 sc=c:0.5 sc=ss s=z:0.4 x=s x=cs x=ct t=c ph=f:0.5 qu=k qu=c \
            c=k g=j:0.4 ge=j:0.4 gu=g:0.5 h=:0.4 th=t:0.4 é=er:0.4 é=ez:0.4 é=ée:0.4 é=ai:0.4 è=ai:0.4 ê=ai:0.4 \
            e=ai:0.5 è=ei:0.5 è=e:0.2 eau=o:0.5 au=o:0.5 eau=au:0.4 en=an:0.4 em=am:0.4 in=ain:0.5 in=ein:0.5 in=un:0.5 \
            im=in:0.4 en=em:0.4 an=am:0.4 y=i:0.4 ill=y ill=ll eu=œu eu=oeu oe=œ:0.2 gn=ni tion=sion:0.4 tion=ssion:0.4 \
            s=:0.7 t=:0.8 d=:0.9 x=:0.9 '=:0.2
            """)
        case .german:
            ("aeiouyäöü", """
            ä=e:0.4 äu=eu:0.4 ai=ei:0.4 ae=ä:0.2 oe=ö:0.2 ue=ü:0.2 v=f:0.4 v=w:0.5 ph=f:0.4 pf=f:0.5 ß=ss:0.2 ß=s:0.3 \
            ss=s:0.35 d=t:0.4 dt=t:0.3 dt=d:0.4 g=k b=p tz=z:0.3 ck=k:0.3 z=ts c=k:0.4 c=z:0.5 cks=x chs=x:0.5 chs=cks:0.5 \
            ks=x ie=i:0.3 ieh=ie:0.3 ih=i:0.3 ih=ie:0.3 h=:0.4 y=i:0.4 y=ü:0.4 ch=sch ch=g sch=sh tion=zion:0.4 \
            iell=iel:0.35 qu=kw
            """)
        case .portuguese:
            ("aeiouáàâãéêíóôõúü", """
            s=z:0.4 s=ss:0.35 s=c:0.4 s=ç:0.4 ss=ç:0.4 ss=c:0.4 sc=c:0.4 sc=ss:0.4 sç=ç:0.4 xc=c:0.4 xc=ss xs=s c=ç:0.2 x=ch:0.4 \
            x=s:0.5 x=z:0.4 x=ss:0.5 x=cs g=j:0.4 h=:0.4 l=u:0.5 e=i:0.4 o=u:0.4 qu=k c=k qu=c ão=am:0.4 ão=ao:0.2 ões=oes:0.2 \
            ou=o:0.5 ei=e:0.5 m=n:0.5 lh=li lh=l nh=ni ei=ê:0.5 des=dis:0.4 r=rr:0.35 r=:0.9
            """)
        case .italian:
            ("aeiouàèéìíòóùú", """
            cq=q:0.3 cq=c:0.4 qu=cu:0.3 cqu=cu:0.4 cqu=qu:0.3 c=q ch=k c=k gn=gni:0.3 gn=ni:0.4 gl=gli:0.4 li=gli:0.5 l=gl sc=sci:0.4 \
            ce=cie:0.3 ge=gie:0.3 sce=scie:0.3 h=:0.4 s=z:0.5 b=p d=t n=m:0.5 ps=s '=:0.2
            """)
        case .russian:
            ("аеёиоуыэюяй", """
            о=а:0.35 е=и:0.35 е=я:0.45 и=я:0.5 и=ы:0.4 е=э:0.35 ё=е:0.1 ё=о:0.35 д=т:0.4 г=к:0.4 б=п:0.4 з=с:0.35 ж=ш:0.4 в=ф:0.4 \
            г=в:0.45 ъ=ь:0.2 ь=:0.4 ъ=:0.4 ться=тся:0.3 тс=ц:0.4 дс=ц:0.4 дц=ц:0.4 сч=щ:0.4 зч=щ:0.4 жч=щ:0.4 ч=ш:0.5 ш=щ:0.5 \
            стн=сн:0.3 здн=зн:0.3 рдц=рц:0.3 лнц=нц:0.3 вств=ств:0.3 ой=ый:0.4 й=:0.7
            """)
        case .ukrainian:
            ("аеєиіїоуюя", """
            е=и:0.35 і=и:0.4 о=у:0.5 о=а:0.45 е=є:0.4 і=ї:0.2 ї=йі:0.4 є=йе:0.4 д=т:0.4 г=к г=ґ:0.2 г=х:0.5 б=п:0.4 з=с:0.35 ж=ш:0.4 \
            в=у:0.5 в=ф '=:0.2 ь=:0.4 '=ь:0.3 тс=ц:0.4 ться=ця:0.4 ться=тся:0.3 шч=щ:0.4 щ=ш:0.5 дз=з стн=сн:0.3 ждн=жн:0.3 \
            йо=ьо:0.4 ість=есть:0.5
            """)
        case .polish:
            ("aeiouyąęó", """
            ó=u:0.3 u=o:0.7 ż=rz:0.3 ż=ź:0.2 rz=sz:0.4 ż=sz:0.5 ch=h:0.3 ą=om:0.4 ą=on:0.4 ą=o:0.5 ę=em:0.4 ę=en:0.4 ę=e:0.2 \
            ą=ę:0.6 ł=l:0.2 ł=u:0.5 i=j:0.5 ii=i:0.35 y=i:0.5 ć=ci:0.3 ś=si:0.3 ź=zi:0.3 ń=ni:0.3 ś=sz ć=cz dz=c dź=ć:0.4 \
            b=p:0.4 d=t:0.4 g=k:0.4 z=s:0.4 w=f:0.4 trz=cz:0.4 dż=cz ks=x v=w:0.3 qu=kw dzi=ci:0.5 j=:0.8 ł=:0.6
            """)
        case .czech:
            ("aeiouyáéěíóúůý", """
            y=i:0.3 ý=í:0.3 y=í:0.4 i=ý:0.4 ú=ů:0.2 ě=je:0.3 ě=ie:0.4 mě=mně:0.3 s=z:0.4 d=t:0.4 b=p:0.4 v=f:0.4 h=ch g=k ž=š:0.5 x=ks \
            q=kv ts=c:0.5 dc=c:0.5 zs=z:0.5 j=:0.6 š=sch
            """)
        case .romanian:
            ("aeiouăâî", """
            î=â:0.1 ș=s:0.2 ț=t:0.2 ea=ia:0.4 ie=e:0.5 ii=i:0.35 iii=ii:0.35 i=:0.6 x=cs:0.4 x=gz:0.4 k=c k=ch ș=sh:0.4 ț=tz:0.4 \
            z=s:0.5 b=p d=t m=n:0.5 oa=o:0.6 h=:0.6 u=:0.8 l=:0.9 y=i w=v ph=f
            """)
        case .dutch:
            ("aeiouyëïéèü", """
            ij=ei:0.3 ij=y:0.2 ij=ie:0.5 ou=au:0.3 d=t:0.4 dt=d:0.3 dt=t:0.3 g=ch:0.4 g=k c=k:0.4 c=s:0.4 z=s:0.4 v=f:0.4 v=w:0.5 ie=i:0.3 \
            oe=u:0.5 eu=u kw=qu:0.4 ks=x:0.4 cc=x:0.6 th=t:0.3 h=:0.5 ch=sch:0.5 ch=sj:0.5 sj=sh:0.4 uw=w:0.4 b=p:0.5 isch=ies:0.4 \
            ë=e:0.1 n=:0.8 ct=kt:0.3 tie=sie:0.4
            """)
        case .swedish:
            ("aeiouyåäöé", """
            ä=e:0.4 å=o:0.4 å=a:0.4 ä=a:0.4 ö=o:0.4 c=k:0.4 c=s:0.4 ck=k:0.3 g=k sj=sch:0.4 sj=stj:0.3 sj=skj:0.3 sj=sk:0.4 sj=ch:0.4 \
            sj=ge:0.5 tj=k:0.4 tj=kj:0.4 sch=ch:0.4 g=j:0.4 gj=j:0.4 hj=j:0.4 lj=j:0.4 dj=j:0.4 x=ks:0.4 cks=x:0.4 v=w:0.3 v=f:0.5 d=t:0.5 \
            z=s:0.4 h=:0.5 er=ar:0.5 gn=ngn:0.4 tion=sion:0.4 tion=sjon:0.4 t=:0.9 d=:0.8 qu=kv m=n ph=f:0.4 th=t:0.3
            """)
        case .turkish:
            ("aeıioöuüâîû", """
            ı=i:0.15 ö=o:0.15 ü=u:0.15 ş=s:0.2 ç=c:0.2 ğ=g:0.2 ğ=:0.4 ğ=y:0.5 ğ=v d=t:0.4 b=p:0.4 g=k:0.5 c=ç:0.2 v=w:0.3 q=k:0.4 z=s:0.4 \
            m=n:0.5 h=:0.6 x=ks:0.4 f=v:0.5 r=:0.9 y=:0.8 a=e:0.5 ş=j
            """)
        case .indonesian:
            ("aeiou", """
            f=p:0.4 v=p:0.4 f=v:0.3 z=j:0.5 z=s:0.4 sy=s:0.4 kh=k:0.4 kh=h:0.5 q=k:0.4 x=ks:0.4 ch=k:0.5 c=k:0.5 tj=c:0.5 dj=j:0.4 h=:0.6 \
            k=:0.7 e=i:0.4 o=u:0.4 y=i:0.4 d=t:0.4 b=p:0.4 g=k:0.5 ai=e:0.5 au=o:0.5 kw=ku:0.3 kw=qu:0.4 a=e:0.5 ie=i:0.5 th=t:0.4 ng=n:0.7 \
            sy=sh:0.4 ph=f:0.4 s=c:0.6
            """)
        case .vietnamese:
            ("aeiouyăâêôơư", """
            s=x:0.4 ch=tr:0.4 d=gi:0.4 d=r:0.6 gi=r:0.6 l=n:0.6 ngh=ng:0.3 gh=g:0.3 ch=t c=k:0.4 c=q:0.5 k=q w=ư:0.3 f=ph:0.4 z=d:0.5 j=gi:0.4 \
            i=y:0.3 iê=yê:0.3 v=d ăc=ăt
            """)
        case .greek:
            ("αεηιουωάέήίόύώϊϋΐΰ", """
            η=ι:0.3 υ=ι:0.3 ει=ι:0.4 οι=ι:0.4 ει=η:0.4 οι=η:0.4 υ=η:0.3 ει=οι:0.4 ε=αι:0.3 ο=ω:0.3 εί=ί:0.4 οί=ί:0.4 εί=ή:0.4 οί=ή:0.4 ή=ί:0.3 \
            ύ=ί:0.3 ύ=ή:0.3 εί=οί:0.4 έ=αί:0.3 ό=ώ:0.3 αυ=αβ:0.5 αυ=αφ:0.5 ευ=εβ:0.5 ευ=εφ:0.5 γγ=γκ:0.3 γκ=γ:0.4 τζ=τσ:0.5 ξ=κσ:0.4 ψ=πσ:0.4 \
            ς=σ:0.2 μπ=π:0.6 ντ=τ:0.6
            """)
        case .hebrew:
            ("אהויע", """
            א=ע:0.4 א=ה:0.4 ט=ת:0.4 כ=ק:0.4 כ=ח:0.4 ח=ה:0.6 ס=ש:0.4 ו=ב:0.5 צ=ז ו=:0.35 י=:0.35 א=:0.5 ה=:0.7 ע=:0.6 ך=כ:0.1 ם=מ:0.1 ן=נ:0.1 \
            ף=פ:0.1 ץ=צ:0.1
            """)
        case .arabic:
            ("اويىأإآؤئء", """
            ه=ة:0.2 ى=ي:0.2 ى=ا:0.4 ض=ظ:0.3 ذ=ز:0.4 ذ=د:0.4 ث=س:0.4 ث=ت:0.4 ت=ط:0.4 س=ص:0.4 د=ض:0.5 ق=ك:0.5 ق=غ:0.5 ت=ة:0.4 ز=ظ:0.5 ح=ه \
            ء=:0.3 ئ=ء:0.3 ؤ=ء:0.3 ئ=ي:0.3 ؤ=و:0.3 ئ=أ:0.3 ؤ=أ:0.3 ا=:0.5 و=:0.6 ي=:0.6
            """)
        case .persian:
            ("اآویئ", """
            ز=ذ:0.3 ز=ض:0.3 ز=ظ:0.3 ذ=ض:0.3 ذ=ظ:0.3 ض=ظ:0.3 س=ص:0.3 س=ث:0.3 ص=ث:0.3 ت=ط:0.3 ح=ه:0.3 غ=ق:0.3 ا=ع:0.4 خوا=خا:0.3 ه=ة:0.2 \
            ء=:0.3 ئ=ی:0.2 و=:0.6 ا=:0.6 ع=:0.4 ه=:0.6 ی=:0.7
            """)
        }
    }
}

/// A one-letter word that needs its accent only in some sentences: Italian "e" (and) and "è" (is).
/// The language models don't keep words this short, so the words on either side vote instead.
struct OneLetterAccent: Sendable {
    let plain: String
    let accented: String
    private let bias: Int
    private let before: [Substring: Int]
    private let after: [Substring: Int]

    /// Votes are ten times the log-odds, learned from the Tatoeba training sentences.
    private init(plain: String, accented: String, bias: Int, before: String, after: String) {
        func votes(_ text: String) -> [Substring: Int] {
            Dictionary(uniqueKeysWithValues: text.split(separator: " ").map { item in
                let mark = item.lastIndex(of: ":")!
                return (item[..<mark], Int(item[item.index(after: mark)...])!)
            })
        }
        self.plain = plain
        self.accented = accented
        self.bias = bias
        self.before = votes(before)
        self.after = votes(after)
    }

    func needsAccent(after previous: String?, before next: String) -> Bool {
        bias + (before[Substring(previous ?? "^")] ?? 0) + (after[Substring(next)] ?? 0) >= 40
    }

    static func of(_ language: KeyboardLanguage) -> OneLetterAccent? { all[language] }

    private static let all: [KeyboardLanguage: OneLetterAccent] = [
        .italian: OneLetterAccent(
            plain: "e", accented: "è", bias: 0,
            before: """
            non:85 si:82 chi:79 che:71 qual:70 l'importante:61 questa:59 domanda:57 amica:56 quello:55 mi:53 \
            ma:52 nome:52 quanto:51 quella:51 preferito:51 problema:50 questo:49 perché:49 ed:47 ci:43 amico:42 \
            oggi:40 forse:40 adesso:38 ti:38 ne:38 gli:37 ciò:37 probabilmente:37 domani:37 però:36 lei:35 \
            quando:35 lui:34 l'islam:34 le:32 vi:32 cui:31 ora:30 se:30 sorella:28 ^:27 cosa:25 \
            macchina:23 libro:21 vita:18 io:-42
            """,
            after: """
            stata:65 stato:64 andato:50 davvero:47 veramente:47 diventato:47 arrivato:46 andata:45 essenziale:45 \
            finita:43 troppo:42 vero:42 morto:42 venuto:42 fondamentale:42 morta:41 diventata:41 importante:40 \
            meglio:40 piaciuto:40 grande:40 rotto:40 piuttosto:39 necessario:39 caduto:39 arrivata:39 \
            possibile:38 finito:38 migliore:38 chiusa:38 chiuso:38 molto:37 sempre:37 tornato:37 abbastanza:37 \
            nato:37 rimasto:36 fatta:36 successo:35 l'unico:35 appena:35 piena:35 quasi:34 piaciuta:34 aperto:34 \
            libero:34 aperta:34 pronta:33 impossibile:33 uscito:33 estremamente:33 passato:33 venuta:32 qua:32 \
            l'unica:32 qualcosa:32 alto:32 difficile:31 inutile:31 cambiato:31 pronto:30 probabile:30 buono:30 \
            entrato:30 completamente:30 rotta:30 partito:30 già:28 fatto:28 permesso:28 riuscito:28 fuori:27 \
            colpa:27 occupato:27 un:26 bravo:26 sposato:26 capitato:26 giusto:26 ancora:25 più:24 qui:24 \
            facile:21 uno:20 bello:20 una:19 così:17 mai:17 tutto:17 solo:16 in:15 quello:14 lei:-29 cosa:-39 \
            mezza:-41 te:-41 chi:-42 delle:-43 ti:-47 ha:-48 ho:-49 non:-52 se:-52 sono:-54 ci:-54 \
            poi:-55 mi:-56 si:-57 gli:-57 voi:-57 io:-62 rima:-63 i:-64 tu:-68 le:-69 basta:-76
            """
        ),
        .french: OneLetterAccent(
            plain: "a", accented: "à", bias: 13,
            before: """
            pas:43 d'aller:39 tout:38 mal:38 commence:38 commencé:37 réussi:37 face:36 prêt:35 rien:34 \
            déménagé:34 appris:34 difficile:33 est:32 mis:32 ressemble:32 arrivé:31 retourné:31 aller:29 \
            c'est:29 rendre:29 parler:27 répondre:27 allé:26 ^:10 ça:-23 monde:-28 quelqu'un:-34 police:-41 \
            vous:-42 lui:-43 l'algérie:-46 nous:-57 qu'on:-57 qu'elle:-58 \
            qui:-63 leur:-64 n'en:-65 elle:-68 qu'il:-69 en:-74 on:-79 les:-79 il:-92 n'y:-93 y:-94
            """,
            after: """
            propos:57 faire:55 l'hôpital:55 l'école:54 ait:52 l'aéroport:52 cause:51 pied:49 qui:47 vous:47 \
            ma:46 nouveau:46 travers:46 l'heure:45 moi:45 manger:45 l'époque:45 partir:44 l'intérieur:43 ne:43 \
            présent:42 me:41 l'aide:41 vélo:41 se:40 l'étranger:40 peine:39 nous:39 l'université:39 la:38 lui:38 \
            notre:38 apprendre:38 mes:37 leur:37 temps:37 boire:37 ce:36 personne:36 dire:36 voir:36 être:36 \
            écrire:36 droite:36 toi:35 côté:35 elle:35 tes:35 jouer:35 mon:34 lire:34 travailler:34 \
            l'extérieur:34 quelle:33 quel:33 comprendre:33 vos:33 te:32 l'aise:32 parler:32 quoi:31 chaque:30 \
            quelqu'un:30 tous:29 cette:26 ton:23 croire:22 rien:21 votre:20 son:16 beaucoup:-27 fait:-30 \
            l'air:-32 du:-32 oublié:-32 vu:-34 bu:-35 toujours:-36 appris:-37 volé:-37 encore:-38 ouvert:-38 \
            appelé:-39 envoyé:-39 entendu:-39 arrêté:-39 à:-40 passé:-41 reçu:-41 parlé:-41 réussi:-41 \
            refusé:-42 vécu:-42 tué:-42 trouvé:-43 peur:-43 écrit:-44 essayé:-44 quitté:-44 laissé:-45 fini:-45 \
            mis:-46 mangé:-46 acheté:-47 demandé:-47 gagné:-48 dû:-49 donné:-50 perdu:-53 décidé:-53 disparu:-55 \
            besoin:-56 dit:-57 déjà:-59 pris:-60 eu:-63 commencé:-64 changé:-64 été:-77
            """
        ),
        .portuguese: OneLetterAccent(
            plain: "e", accented: "é", bias: -12,
            before: """
            não:79 qual:74 quem:66 que:62 essa:61 esta:60 esse:57 este:55 já:55 também:52 isso:51 ainda:50 \
            isto:49 ela:48 onde:48 nome:48 mas:46 porque:46 aquela:44 e:43 como:42 quanto:42 ele:41 nunca:41 \
            hoje:39 você:38 objetivo:38 fazer:37 aquele:37 problema:35 amanhã:35 se:34 deles:33 ninguém:33 \
            quando:32 filme:32 sempre:32 só:31 sonho:31 dele:30 agora:30 livro:29 irmã:29 nada:27 aquilo:27 \
            lugar:27 dela:25 tudo:25 ^:24 mulher:22 homem:21 país:21 cidade:17 vida:15 casa:14 eu:-22 vinte:-35 \
            trinta:-38
            """,
            after: """
            possível:55 necessário:53 feita:53 verdade:48 chamado:47 considerada:47 chamada:47 capaz:46 \
            considerado:46 pequeno:44 melhor:43 importante:43 composta:43 difícil:42 usado:42 feito:42 \
            conhecida:42 igual:42 realmente:41 impossível:41 algo:41 bastante:41 responsável:41 comum:41 caro:41 \
            pequena:41 falado:41 proibido:40 composto:40 claro:39 usada:39 muito:38 preciso:38 perigoso:38 \
            suficiente:38 tão:37 permitido:37 incrível:37 extremamente:37 conhecido:36 jovem:36 provável:36 \
            casado:36 frequentemente:36 fácil:35 diferente:35 aquele:34 exatamente:34 perfeito:34 útil:34 \
            ruim:34 bom:33 canadense:33 teu:33 branca:31 hora:30 maior:30 bonita:29 rico:29 certo:29 boa:28 \
            um:27 meu:27 bem:27 sempre:26 grande:26 uma:25 essa:24 esse:23 apenas:22 mais:21 minha:21 como:15 \
            tudo:15 o:9 que:9 a:8 da:-10 em:-13 na:-14 você:-14 no:-15 com:-16 ao:-19 não:-21 meia:-22 das:-22 \
            cinco:-24 são:-27 nunca:-27 se:-28 ela:-28 já:-28 tem:-30 está:-30 lhe:-31 nem:-32 todos:-33 \
            saiu:-33 depois:-34 suas:-34 começou:-35 disse:-39 outras:-41 foi:-45 as:-46 é:-46 os:-48 outros:-48 \
            seus:-48 eu:-65
            """
        )
    ]
}

extension Completions {
    /// What a misspelled word was meant to be, and how close the spellings sound.
    struct Misspelling {
        let word: String
        let cost: Double
        let score: Double
    }

    /// Finds the word that sounds most like `typed` and suits the sentence. `guesses` come from the
    /// system dictionary. `slip` is the best guess if a finger slipped instead. Overruling it takes a
    /// clear lead. Without a dictionary (`isVerified` is false), `typed` could be a real word that the
    /// vocabulary leaves out, so it has to be closer.
    func misspelling(of typed: String, guesses: [String], isVerified: Bool = true, slip: String?, language: KeyboardLanguage,
                     surrounding: SurroundingContext, prediction: EnglishPredictor.Prediction,
                     model: ContextLanguageModel) -> Misspelling? {
        let lexicon = SwipeLexicon.shared(for: language)
        let sounds = SpellingSounds.of(language)
        let letters = sounds.letters(typed)
        let count = typed.count
        let isEnglish = language == .english
        let allowance = isEnglish ? (count <= 5 ? 0.6 : min(2.2, 0.2 * Double(count)))
            : !isVerified ? min(1.2, 0.15 * Double(count))
            : count <= 5 ? 0.8 : min(2.6, 0.25 * Double(count))
        func score(_ word: String, cost: Double, guess: Int?) -> Double {
            let fit = model.contextualFit(for: word, in: surrounding)
            let evidence = prediction.languageScore(word, rank: lexicon.commonWords[word], fit: fit)
            return evidence - 3 * cost + (guess.map { $0 < 2 } == true ? 0.6 : 0)
        }

        var seen = Set<String>()
        var matches = [Misspelling]()
        func consider(_ word: String, guess: Int? = nil) {
            guard seen.insert(word).inserted, word != typed,
                  word.allSatisfy({ $0.isLetter || $0 == "'" && language != .english }),
                  !SwipeLexicon.isExcludedCompletion(word),
                  let cost = sounds.cost(letters, sounds.letters(word), limit: allowance) else { return }
            // Ask for more evidence before choosing an uncommon word or changing a short one.
            if lexicon.commonWords[word] == nil {
                guard count >= 7, let guess, guess < 2, cost <= 1,
                      isEnglish || lexicon.containsSpelling(word) else { return }
            }
            matches.append(Misspelling(word: word, cost: cost, score: score(word, cost: cost, guess: guess)))
        }
        for (index, guess) in guesses.enumerated() {
            let lower = language.lowercased(guess)
            // The dictionary offers names too. German nouns are capitalized for another reason.
            if guess == lower || lexicon.canonicalForms[lower] == guess { consider(lower, guess: index) }
        }
        lexicon.forEachSimilarSpelling(to: typed) { consider($0) }
        guard let best = matches.max(by: { ($0.score, $1.word) < ($1.score, $0.word) }) else { return nil }
        // Longer words leave less room for coincidence.
        guard best.score >= (isVerified ? -12 : -10) - 0.5 * Double(count - 5),
              !matches.contains(where: { $0.word != best.word && $0.word != slip && best.score - $0.score < 2 }) else { return nil }
        // Other system dictionaries miss a lot of inflected words. If the vocabulary has this one, only
        // a much more common word is worth the change.
        if !isEnglish, lexicon.containsSpelling(typed),
           (lexicon.commonWords[best.word] ?? .max) >= 3_000 || best.cost > 1 { return nil }
        if let slip, slip != best.word {
            // A slip and a mistake can explain the same letters. Changing the answer takes a clear lead,
            // and more of one if the other word is about as close.
            let slipCost = sounds.cost(letters, sounds.letters(slip), limit: 4) ?? 4
            let guess = guesses.firstIndex { language.lowercased($0) == slip }
            let lead = (best.cost <= slipCost - 0.3 ? 3.0 : 5.0) - (isEnglish ? 0 : 1)
            guard best.score - score(slip, cost: slipCost, guess: guess) >= lead else { return nil }
        }
        return best
    }

    /// Finishing the next word can settle an accent or an apostrophe that was ambiguous on its own, as
    /// in "se que" or "la cose". Compares the sentence so far with and without the change.
    func accentSettled(byNext next: String, for word: String, in prior: WordContext) -> String? {
        let language = prior.language
        if let pair = OneLetterAccent.of(language), word == pair.plain {
            let surrounding = prior.surrounding
            let previous = surrounding.atSentenceStart || surrounding.previous1 == nil ? nil : surrounding.previous1
            return pair.needsAccent(after: previous, before: next) ? pair.accented : nil
        }
        let lexicon = SwipeLexicon.shared(for: language)
        guard let predictor = lexicon.predictor else { return nil }
        var spellings = lexicon.foldedSpellings[word] ?? []
        if let pair = language.ambiguousDiacriticPairs[word] { spellings.append(pair) }
        spellings += lexicon.apostropheSpellings[word] ?? []
        guard !spellings.isEmpty else { return nil }
        let start = predictor.predict(history: prior.history)
        guard let place = start.logProbabilities(for: word)?.context else { return nil }
        // The next word may be missing its accent too, as in "no se que".
        let nexts = Set([next] + (lexicon.foldedSpellings[next] ?? []) + (language.ambiguousDiacriticPairs[next].map { [$0] } ?? []))
        func follow(_ choice: String) -> Double? {
            let prediction = predictor.predict(history: prior.history + [choice])
            return nexts.compactMap { prediction.logProbabilities(for: $0)?.context }.max()
        }
        guard let plain = follow(word) else { return nil }
        var best: (word: String, lead: Double)?
        for spelling in spellings {
            let lower = language.lowercased(spelling)
            guard lower != word, let accented = start.logProbabilities(for: lower)?.context,
                  let following = follow(lower) else { continue }
            let lead = accented - place + following - plain
            if lead > best?.lead ?? -.infinity { best = (spelling, lead) }
        }
        guard let best, best.lead >= 2.5 else { return nil }
        return best.word
    }
}

extension KeyboardLanguage {
    /// Everyday misspellings that drop a syllable or a space, land closer to another word or come out
    /// too uncertain for `Completions.misspelling` to judge. These change without looking at the sentence,
    /// so words with another meaning stay out, such as Turkish "tabi" (subject to) and Romanian "mia"
    /// (thousandth). So do spellings that people choose, such as Turkish "nerde" and Greek "συγνώμη".
    /// "Calender" and "incase" are rare English words, but Apple's keyboard always changes them too.
    var everydayMisspellings: [String: String] { Self.everydayMisspellings[self] ?? [:] }

    private static let everydayMisspellings: [KeyboardLanguage: [String: String]] = [
        .english: [
            "accidently": "accidentally", "amature": "amateur", "ammend": "amend", "anual": "annual",
            "apolagize": "apologize", "arguement": "argument", "basicly": "basically", "brocolli": "broccoli",
            "calender": "calendar", "catagory": "category", "comfterble": "comfortable", "defiantely": "definitely",
            "definatly": "definitely", "defintly": "definitely", "desicion": "decision", "desparate": "desperate",
            "easly": "easily", "equiptment": "equipment", "extravagent": "extravagant", "extreamly": "extremely",
            "fourty": "forty", "futher": "further", "garentee": "guarantee", "grammer": "grammar",
            "greatful": "grateful", "greatfull": "grateful", "heighth": "height", "hospitle": "hospital",
            "incase": "in case", "jelious": "jealous", "jewelery": "jewelry", "lazer": "laser", "liscense": "license",
            "lisence": "license", "maintainance": "maintenance", "neice": "niece", "nineth": "ninth",
            "noone": "no one", "occurance": "occurrence", "occured": "occurred", "occuring": "occurring",
            "offen": "often", "particurly": "particularly", "peice": "piece", "perminant": "permanent",
            "persue": "pursue", "privelege": "privilege", "privledge": "privilege", "probly": "probably",
            "publically": "publicly", "reccomend": "recommend", "recepie": "recipe", "recipie": "recipe",
            "refered": "referred", "rember": "remember", "repitition": "repetition", "restaraunt": "restaurant",
            "resteraunt": "restaurant", "restraunt": "restaurant", "resturaunt": "restaurant", "rythem": "rhythm",
            "sandwhich": "sandwich", "schedual": "schedule", "sence": "sense", "sory": "sorry", "speach": "speech",
            "specialy": "specially", "stomache": "stomach", "stomack": "stomach", "sugest": "suggest",
            "suprizingly": "surprisingly", "tempature": "temperature", "tounge": "tongue", "tradegy": "tragedy",
            "twelth": "twelfth", "tyrany": "tyranny", "unfortunetly": "unfortunately", "vaccum": "vacuum",
            "vacume": "vacuum", "vehical": "vehicle", "visable": "visible", "wellcome": "welcome",
            "wendsday": "Wednesday", "wensday": "Wednesday", "wich": "which", "yatch": "yacht"
        ],
        .spanish: [
            "aver": "a ver", "haver": "haber", "aiga": "haya", "haiga": "haya", "hiba": "iba", "hize": "hice",
            "hizistes": "hiciste", "hicistes": "hiciste", "dijistes": "dijiste", "fuistes": "fuiste",
            "vinistes": "viniste", "osea": "o sea", "porfavor": "por favor", "porfabor": "por favor",
            "aveces": "a veces", "aveses": "a veces", "derrepente": "de repente", "enserio": "en serio",
            "talves": "tal vez", "empeze": "empecé", "grasias": "gracias", "llendo": "yendo", "cojer": "coger",
            "corason": "corazón", "cansion": "canción", "atravez": "a través", "conciente": "consciente",
            "quizo": "quiso", "tanbien": "también", "tambein": "también", "entoces": "entonces",
            "lapizes": "lápices", "llo": "yo", "nadien": "nadie", "ahy": "ahí"
        ],
        .french: [
            "parceque": "parce que", "biensur": "bien sûr", "biensûr": "bien sûr", "quesque": "qu'est-ce que",
            "apeller": "appeler", "appeller": "appeler", "apelle": "appelle", "connection": "connexion",
            "defois": "des fois", "cauchemard": "cauchemar", "evidemment": "évidemment",
            "rendezvous": "rendez-vous", "aprés": "après", "quelquechose": "quelque chose",
            "quelqun": "quelqu'un", "traffic": "trafic", "language": "langage", "ocuper": "occuper",
            "occurence": "occurrence", "bonjours": "bonjour", "enfaite": "en fait", "enfait": "en fait",
            "chaqun": "chacun", "conaitre": "connaître", "na": "n'a", "ny": "n'y", "quon": "qu'on",
            "jen": "j'en", "tai": "t'ai", "men": "m'en", "nen": "n'en", "jy": "j'y"
        ],
        .german: [
            "garnicht": "gar nicht", "garnichts": "gar nichts", "garkein": "gar kein", "garkeine": "gar keine",
            "garkeinen": "gar keinen", "aufjedenfall": "auf jeden Fall", "aufeinmal": "auf einmal",
            "achso": "ach so", "immernoch": "immer noch", "packet": "Paket", "karierre": "Karriere",
            "kariere": "Karriere", "brilliant": "brillant", "billiard": "Billard", "zumindestens": "zumindest",
            "lizens": "Lizenz", "bißchen": "bisschen", "endschuldige": "entschuldige", "hälst": "hältst"
        ],
        .portuguese: [
            "concerteza": "com certeza", "derrepente": "de repente", "porisso": "por isso",
            "porfavor": "por favor", "apartir": "a partir", "menas": "menos", "excessão": "exceção",
            "excessao": "exceção", "previlégio": "privilégio", "previlegio": "privilégio",
            "impecilho": "empecilho", "iorgute": "iogurte", "asterístico": "asterisco", "pobrema": "problema",
            "poblema": "problema", "enchada": "enxada", "concientizar": "conscientizar",
            "expontâneo": "espontâneo", "frustado": "frustrado", "sombrançelha": "sobrancelha"
        ],
        .italian: [
            "qual'è": "qual è", "qual'e": "qual è", "daccordo": "d'accordo", "dacordo": "d'accordo",
            "cè": "c'è", "pò": "po'", "po": "po'", "nè": "né", "fà": "fa", "sà": "sa", "và": "va", "sò": "so",
            "stò": "sto", "quì": "qui", "quà": "qua", "scenza": "scienza", "igene": "igiene", "aqua": "acqua",
            "valige": "valigie", "metereologia": "meteorologia", "metereologico": "meteorologico"
        ],
        .russian: [
            "вообщем": "в общем", "вобщем": "в общем", "всмысле": "в смысле", "покачто": "пока что",
            "непонимаю": "не понимаю", "незнаю": "не знаю", "немогу": "не могу", "нехочу": "не хочу",
            "небыло": "не было", "неможет": "не может", "небудет": "не будет", "тоесть": "то есть",
            "потомучто": "потому что", "потомушто": "потому что", "какбудто": "как будто", "чтоли": "что ли",
            "врятли": "вряд ли", "всетаки": "всё-таки", "всёравно": "всё равно", "всеравно": "всё равно",
            "всеже": "всё же", "всёже": "всё же", "кстате": "кстати", "спасиба": "спасибо", "придти": "прийти",
            "координально": "кардинально", "аппеляция": "апелляция", "агенство": "агентство", "както": "как-то",
            "какойто": "какой-то", "какието": "какие-то", "ктото": "кто-то", "чтото": "что-то",
            "гдето": "где-то", "когдато": "когда-то", "почемуто": "почему-то", "исскуство": "искусство",
            "колеги": "коллеги", "сичас": "сейчас", "чево": "чего", "ево": "его", "лутше": "лучше",
            "лудше": "лучше", "здача": "сдача", "будте": "будьте", "кароче": "короче",
            "мущина": "мужчина", "мущины": "мужчины"
        ],
        .arabic: [
            "هاذا": "هذا", "هاذه": "هذه", "ذالك": "ذلك", "لاكن": "لكن", "انشاءالله": "إن شاء الله",
            "إنشاءالله": "إن شاء الله", "انشالله": "إن شاء الله", "اللة": "الله", "شكرآ": "شكرا",
            "ضروف": "ظروف", "نضام": "نظام", "انتضار": "انتظار", "الانتضار": "الانتظار", "أنتضر": "أنتظر",
            "لحضة": "لحظة", "موضف": "موظف", "بالظبط": "بالضبط", "الظابط": "الضابط", "أيظا": "أيضا",
            "ايظا": "أيضا", "شئ": "شيء", "اللذي": "الذي", "اللتي": "التي"
        ],
        .turkish: [
            "yanlız": "yalnız", "yalnış": "yanlış", "herşey": "her şey", "herşeyi": "her şeyi",
            "herşeye": "her şeye", "birşey": "bir şey", "birşeyi": "bir şeyi", "birşeyler": "bir şeyler",
            "hiçbirşey": "hiçbir şey", "birtek": "bir tek", "birsürü": "bir sürü", "birgün": "bir gün",
            "birdaha": "bir daha", "hergün": "her gün", "heryer": "her yer", "heryerde": "her yerde",
            "herzaman": "her zaman", "hoşgeldin": "hoş geldin", "hoşgeldiniz": "hoş geldiniz",
            "hoşbulduk": "hoş bulduk", "hoşçakal": "hoşça kal", "hiçkimse": "hiç kimse", "pekçok": "pek çok",
            "arasıra": "ara sıra", "yada": "ya da", "tabiki": "tabii ki", "tabiiki": "tabii ki",
            "orjinal": "orijinal", "şöför": "şoför", "klavuz": "kılavuz", "traş": "tıraş", "ünvan": "unvan",
            "asvalt": "asfalt", "laboratuar": "laboratuvar", "taktir": "takdir", "müsade": "müsaade",
            "müracat": "müracaat", "kiprit": "kibrit"
        ],
        .indonesian: [
            "dimana": "di mana", "disini": "di sini", "disana": "di sana", "disitu": "di situ",
            "kesini": "ke sini", "kesana": "ke sana", "kemana": "ke mana", "darimana": "dari mana",
            "dirumah": "di rumah", "kerumah": "ke rumah", "terimakasih": "terima kasih",
            "trimakasih": "terima kasih", "aktifitas": "aktivitas", "kwalitas": "kualitas",
            "kwitansi": "kuitansi", "nopember": "november", "pebuari": "februari", "pebruari": "februari",
            "propinsi": "provinsi", "sekertaris": "sekretaris", "kuwatir": "khawatir", "kawatir": "khawatir",
            "jadual": "jadwal", "sistim": "sistem", "ijin": "izin", "jaman": "zaman", "resiko": "risiko",
            "silahkan": "silakan", "apotik": "apotek", "nasehat": "nasihat", "obyek": "objek",
            "subyek": "subjek", "analisa": "analisis", "hipotesa": "hipotesis", "standarisasi": "standardisasi"
        ],
        .vietnamese: [
            "nghành": "ngành", "sữ": "sử", "ngỉ": "nghỉ", "ngĩ": "nghĩ", "ngĩa": "nghĩa", "nge": "nghe",
            "ngề": "nghề", "gê": "ghê", "gế": "ghế", "gé": "ghé", "gét": "ghét", "gép": "ghép",
            "ngiên": "nghiên", "ngiệp": "nghiệp", "giử": "giữ", "xắp": "sắp", "tuỵêt": "tuyệt"
        ],
        .dutch: [
            "zowiezo": "sowieso", "zoiezo": "sowieso", "zoizo": "sowieso", "onmiddelijk": "onmiddellijk",
            "eigelijk": "eigenlijk", "natuurlik": "natuurlijk", "kompleet": "compleet", "kontakt": "contact",
            "lokatie": "locatie", "mischien": "misschien", "meschien": "misschien", "missien": "misschien",
            "moelijk": "moeilijk", "paralel": "parallel", "faliet": "failliet", "ofzo": "of zo"
        ],
        .polish: [
            "napewno": "na pewno", "wogóle": "w ogóle", "wogule": "w ogóle", "narazie": "na razie",
            "poprostu": "po prostu", "niewiem": "nie wiem", "niemam": "nie mam", "niemoge": "nie mogę",
            "niemogę": "nie mogę", "niebyło": "nie było", "niemożna": "nie można", "dowidzenia": "do widzenia",
            "wziąść": "wziąć", "poszłem": "poszedłem", "przyszłem": "przyszedłem", "weszłem": "wszedłem",
            "włanczać": "włączać", "wyłanczać": "wyłączać", "włancz": "włącz", "rozumię": "rozumiem",
            "umię": "umiem", "muj": "mój", "tesz": "też", "jusz": "już", "jóż": "już", "mugł": "mógł",
            "durzo": "dużo", "rzeby": "żeby", "spowrotem": "z powrotem", "zpowrotem": "z powrotem",
            "zpowodu": "z powodu", "bende": "będę", "bendę": "będę", "krul": "król", "hcę": "chcę",
            "wkońcu": "w końcu"
        ],
        .persian: [
            "حظرت": "حضرت", "لزت": "لذت", "بلاخره": "بالاخره", "خاهش": "خواهش", "خاب": "خواب", "صهبت": "صحبت",
            "هتما": "حتما", "لتفا": "لطفا", "مسعله": "مسئله", "قذا": "غذا", "اتاغ": "اتاق", "بذرگ": "بزرگ",
            "خوانواده": "خانواده", "ترجیه": "ترجیح"
        ],
        .ukrainian: [
            "будьласка": "будь ласка", "нажаль": "на жаль", "доречі": "до речі", "впринципі": "в принципі",
            "всеодно": "все одно", "незнаю": "не знаю", "неможу": "не можу", "нехочу": "не хочу",
            "небуде": "не буде", "сьодні": "сьогодні", "будте": "будьте", "життє": "життя", "память": "пам'ять",
            "знаеш": "знаєш", "маеш": "маєш", "щос": "щось"
        ],
        .swedish: [
            "tillexempel": "till exempel", "tillslut": "till slut", "apsolut": "absolut",
            "resturang": "restaurang", "resturant": "restaurang", "abbonemang": "abonnemang", "helsa": "hälsa",
            "kolega": "kollega", "parantes": "parentes"
        ],
        .hebrew: [
            "תודא": "תודה", "טודה": "תודה", "אחשיו": "עכשיו", "היתי": "הייתי", "כושב": "חושב",
            "מישהוא": "מישהו", "הולח": "הולך", "צריכ": "צריך", "תוב": "טוב", "רוצא": "רוצה"
        ],
        .greek: [
            "είμε": "είμαι", "είσε": "είσαι", "έχο": "έχω", "έχης": "έχεις", "κάνο": "κάνω", "θέλο": "θέλω",
            "ξέρο": "ξέρω", "πάο": "πάω", "σιγνώμη": "συγγνώμη", "συγνόμη": "συγγνώμη", "μαζύ": "μαζί",
            "μαζή": "μαζί", "πολί": "πολύ", "πολή": "πολύ", "κε": "και", "αλλοιώς": "αλλιώς", "όπος": "όπως",
            "ερότηση": "ερώτηση", "μύνημα": "μήνυμα", "λυπόν": "λοιπόν"
        ],
        .czech: [
            "výjmka": "výjimka", "ssebou": "s sebou", "naschledanou": "na shledanou",
            "nazhledanou": "na shledanou", "odemně": "ode mě", "semnou": "se mnou", "smnou": "se mnou",
            "stejňe": "stejně", "skoušet": "zkoušet", "zpolečně": "společně", "zapoměl": "zapomněl",
            "mišlenka": "myšlenka", "byjsem": "byl jsem"
        ],
        .romanian: [
            "sint": "sunt", "vroiam": "voiam", "vroiai": "voiai", "vroia": "voia", "dealungul": "de-a lungul",
            "deasemenea": "de asemenea", "deobicei": "de obicei", "deacord": "de acord", "dinou": "din nou",
            "intradevar": "într-adevăr", "intradevăr": "într-adevăr", "întradevăr": "într-adevăr",
            "nam": "n-am", "miai": "mi-ai", "miam": "mi-am", "iam": "i-am", "tiam": "ți-am",
            "dintro": "dintr-o", "dintrun": "dintr-un", "întrun": "într-un", "intrun": "într-un",
            "întro": "într-o", "printrun": "printr-un", "printro": "printr-o", "insfarsit": "în sfârșit",
            "însfârșit": "în sfârșit", "servici": "serviciu", "repercursiune": "repercusiune"
        ]
    ]
}
