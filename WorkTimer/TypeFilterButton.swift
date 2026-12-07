//
//  TypeFilterButton.swift
//  WorkTimer
//
//  Bouton du filtre par type de la liste des journées.
//

import SwiftUI

struct TypeFilterButton: View {
    let type: WorkDayType?
    @Binding var selectedType: WorkDayType?
    let icon: String
    let color: Color
    let onSelect: () -> Void
    
    private var isSelected: Bool {
        if type == nil {
            return selectedType == nil
        } else {
            return type == selectedType
        }
    }
    
    var body: some View {
        Button(action: {
            withAnimation(DS.Animation.micro) {
                selectedType = type
                onSelect()
            }
        }) {
            HStack {
                Image(systemName: icon)
                    .foregroundStyle(color)
                    .frame(width: 24, height: 24)
                
                Text(type?.localizedName ?? "filter.all".localized)
                    .fontWeight(isSelected ? .semibold : .regular)
                
                Spacer()
                
                if isSelected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.blue)
                }
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 12)
            .background(isSelected ? Color.blue.opacity(0.1) : Color.clear)
            .clipShape(.rect(cornerRadius: 8))
        }
        .buttonStyle(PlainButtonStyle())
    }
}
