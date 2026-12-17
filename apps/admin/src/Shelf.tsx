import type { FormKey } from './api/types'

const ink = '#123c35'
const teal = '#007661'
const lime = '#d7f583'
const paper = '#f8faf3'

function Barcode() {
  return <path fill={ink} d="M0 0h3v17H0zm5 0h1v17H5zm4 0h4v17H9zm6 0h2v17h-2zm4 0h1v17h-1zm3 0h5v17h-5zm7 0h1v17h-1zm3 0h2v17h-2zm4 0h3v17h-3zm5 0h1v17h-1zm4 0h3v17h-3zm5 0h1v17h-1zm3 0h4v17h-4z" />
}

function Milk() {
  return <g>
    <path fill="#79cbbb" d="M0 70 28 20V4L130 4v16l25 24v182l-50 26L0 252Z" />
    <path fill="#bbdfd0" d="M105 70 155 44v182l-50 26Z" />
    <path fill={paper} d="M0 70h105v182H0Z" />
    <path fill="#dfebe1" d="m0 70 28-50h102l-25 50z" />
    <path fill={lime} d="M28 4h102v16H28z" />
    <path fill={teal} d="M0 202c18-35 45 29 105-18v68H0Z" />
    <path fill="#005748" d="m105 184 50-26v68l-50 26Z" />
    <g transform="translate(53 137)">
      <path fill={teal} d="M0-40C-10-25-30-6-30 9a30 30 0 0 0 60 0C30-6 10-25 0-40Z"/>
      <path d="M-17 8q0 13 14 17" stroke={lime} strokeWidth="5" strokeLinecap="round" fill="none" />
    </g>
    <g transform="translate(77 42) rotate(-7)">
      <ellipse rx="18" ry="9" fill="#6ba18d" />
      <path d="M-18 0v-8h36v8a18 9 0 0 1-36 0" fill="#005748" />
      <ellipse cy="-8" rx="18" ry="9" fill={teal} />
    </g>
    <path d="M116 88l26-14m-26 24 26-14m-26 24 16-9" stroke="#528975" strokeWidth="4" />
    <g transform="translate(115 135) skewY(-27) scale(.5 1)"><Barcode /></g>
    <path d="M15 224h33m-33 9h15" stroke={lime} strokeWidth="4" />
  </g>
}

function Leaf({ transform, color }: { transform: string; color: string }) {
  return <g transform={transform}>
    <path fill={color} d="M0 0C-27-19-33-36-26-53q-26-25 4-41-3-25 17-28c19-4 32 15 26 29q25 12 6 36Q39-32 0 0Z" />
    <path fill="none" stroke={ink} strokeOpacity=".53" strokeWidth="3" strokeLinecap="round"
      d="M1 0Q-5-51 1-102M0-39l15-18M-2-58l-15-17M-1-76l12-14" />
  </g>
}

function Tomato({ transform }: { transform: string }) {
  return <g transform={transform}>
    <path fill="#e6805e" d="M-32 6Q-37-23-8-28 25-35 32-7C40 41-24 47-32 6Z" />
    <path fill="#ffa27c" d="M-27 4C-27-35 26-36 25-1 26 29-20 36-27 4" />
    <path fill={teal} d="M-5-26l-18 11 19-4L3-6l3-14 17-1-16-6 4-15-9 13-13-7Z" />
  </g>
}

function Produce() {
  return <g>
    <path fill="#075147" d="M0 138 54 110h211l-54 28v95L0 233Z"/>
    <Leaf transform="translate(88 138) rotate(-43)" color="#88cba3" />
    <Leaf transform="translate(88 151) rotate(-13) scale(1.16)" color={lime} />
    <Leaf transform="translate(102 157) rotate(24)" color="#5bb394" />
    <Leaf transform="translate(188 128) rotate(41) scale(.94)" color="#88cba3" />
    <Leaf transform="translate(194 122) rotate(9) scale(.87)" color={lime} />
    <Leaf transform="translate(201 131) rotate(61) scale(.64)" color="#7ab579" />
    <Tomato transform="translate(148 108) scale(1.2)" />
    <Tomato transform="translate(199 124)" />
    <Tomato transform="translate(96 132)" />
    <path fill="#357e69" d="m211 138 54-28v95l-54 28Z" />
    <path fill="#82c7a8" d="M0 138h211v95H0Z" />
    <path fill={ink} d="M0 164h211v7H0zm0 36h211v7H0zM211 164l54-28v7l-54 28zm0 36 54-28v7l-54 28z"/>
    <path fill="#acd9b4" d="M6 138h19v95H6zm180 0h19v95h-19z"/>
    <path fill={lime} d="M37 180h81v42H37z"/>
    <g transform="translate(49 193)"><Barcode /></g>
  </g>
}

export function Product({ formKey }: { formKey: FormKey }) {
  return <svg className={'product ' + formKey} viewBox="0 0 152 134" aria-hidden="true">
    <path d="M0 111h152v5H0Z" fill={ink} opacity=".08" />
    {formKey === 'dairy' ?
      <g transform="translate(46 10) scale(.4)"><Milk /></g> :
      <g transform="translate(20 13) scale(.42)"><Produce /></g>}
  </svg>
}

export function Shelf() {
  return <svg className="shelf" viewBox="0 0 608 430" aria-hidden="true">
    <g stroke="#3d655c" strokeWidth="1.25" fill="none">
      <path d="M7 302h451l148-77M7 363h451l148-77M53 278l116-60h414M124 38v248m418-250v209M89 19v265m487-239v188"/>
      <path d="M69 188h251m99-89h154M310 44v115" strokeDasharray="3 8"/>
      <circle cx="318" cy="193" r="160" />
      <circle cx="318" cy="193" r="137" strokeDasharray="2 7" />
    </g>
    <path fill="#0b302b" d="M54 318h414v36H54Z" />
    <path fill="#217866" d="m46 292 130-69h391l-129 69Z" />
    <path fill="#0b5147" d="m438 292 129-69v34l-129 69Z" />
    <path fill="#aed4bb" d="M46 292h392v34H46Z" />
    <path fill="#d4ecd6" d="M46 292h392v7H46Z" />
    <path fill="#123d35" d="M86 287 198 249h303l-72 38Z" opacity=".7"/>
    <g transform="translate(127 58) scale(.9)"><Milk /></g>
    <g transform="translate(221 64) scale(.92)"><Produce /></g>
    <rect x="87" y="306" width="75" height="25" rx="1" fill={paper} />
    <g transform="translate(96 310)"><Barcode /></g>
    <g transform="translate(300 263) rotate(9)">
      <path fill="#071f1d" opacity=".25" d="M19 11h133v107H19z" />
      <path fill={paper} d="M0 0h139v122l-7-5-6 5-6-5-7 5-6-5-6 5-6-5-7 5-6-5-6 5-6-5-7 5-6-5-6 5-6-5-7 5-6-5-6 5-6-5-7 5-6-5-7 5Z" />
      <path d="M18 22h48M18 32h34" stroke={ink} strokeWidth="5" />
      <path d="M18 55h104M18 67h104M18 79h104" stroke="#a2c6b3" strokeWidth="4" strokeDasharray="64 12 28"/>
      <g transform="translate(18 92) scale(1.31 .77)"><Barcode /></g>
      <circle cx="125" cy="14" r="35" fill={lime} />
      <path d="m109 15 10 10 21-23" fill="none" stroke={ink} strokeWidth="6" strokeLinecap="round" strokeLinejoin="round" />
    </g>
    <path d="M53 217v23m-11-12h22m424-148v22m-11-11h22m-53-48v11m-5-5h11" stroke={lime} strokeLinecap="round" strokeWidth="3" />
  </svg>
}
